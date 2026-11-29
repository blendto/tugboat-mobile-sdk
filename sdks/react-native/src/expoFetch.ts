/**
 * Records Expo's `fetch` on iOS (BLE-745).
 *
 * `expo/fetch` on iOS builds its own `URLSession`, so React Native's networking never sees it and the
 * native recorder (`TugboatHTTPRequestHandler`) cannot either. This is the one capture path done in
 * JavaScript: a wrapper around the global `fetch` that tells the Swift host a call began and how it
 * ended (`Tugboat.beginNetworkCall`). The request is never touched: the arguments go through
 * unchanged and the caller gets a promise derived from the original (same `Response`, same error object, and an
 * unhandled rejection stays unhandled).
 *
 * Only scheme, host and path cross the bridge, never the query, fragment or user info.
 */

/** What native does with a call: `begin` when the request starts, `end` when it settles. */
export interface FetchBridge {
  begin(id: string, method: string, url: string): void;
  end(id: string, outcome: FetchOutcome, statusCode: number): void;
}

/** The engine's `network_call` outcomes this wrapper can report. */
export type FetchOutcome = 'response' | 'network_error' | 'cancelled';

type AnyFetch = (...args: any[]) => any;

/** Marks a wrapper; the value is the function it wraps. */
const WRAPPED = Symbol.for('tugboat.fetch.wrapped');
/** Expo marks every global it installs (`expo/src/winter/installGlobal.ts`); React Native's own `fetch` has none. */
const EXPO_BUILTIN = Symbol.for('expo.builtin');

/** Unique per JavaScript context, so a reload's ids never meet the earlier context's. */
const idPrefix = `f${Date.now().toString(36)}-`;
let idCount = 0;

/**
 * `scheme://host/path` of a request target: no query, no fragment, no user info. Null when it is not
 * an absolute http(s) URL (nothing is recorded then). Never throws.
 */
export function recordableUrl(input: unknown): string | null {
  try {
    let text: unknown = input;
    if (text != null && typeof text === 'object') text = (text as { url?: unknown }).url ?? String(text);
    if (typeof text !== 'string') return null;
    const match = /^\s*(https?):\/\/([^/?#]*)([^?#]*)/i.exec(text);
    if (match == null) return null;
    const authority = match[2].slice(match[2].lastIndexOf('@') + 1);
    if (authority === '') return null;
    return `${match[1].toLowerCase()}://${authority}${match[3]}`;
  } catch {
    return null;
  }
}

function methodOf(args: unknown[]): string {
  const init = args[1] as { method?: unknown } | undefined;
  const input = args[0] as { method?: unknown } | undefined;
  const method = init?.method ?? (input != null && typeof input === 'object' ? input.method : undefined);
  return typeof method === 'string' && method.trim() !== '' ? method.trim().toUpperCase() : 'GET';
}

function signalOf(args: unknown[]): { aborted?: boolean } | undefined {
  const init = args[1] as { signal?: { aborted?: boolean } } | undefined;
  const input = args[0] as { signal?: { aborted?: boolean } } | undefined;
  return init?.signal ?? (input != null && typeof input === 'object' ? input.signal : undefined) ?? undefined;
}

/** True for a `fetch` Expo installed as the global (not React Native's own). */
export function isExpoFetch(candidate: unknown): boolean {
  return typeof candidate === 'function' && (candidate as any)[EXPO_BUILTIN] === true;
}

/** True when `candidate` is a wrapper made here. */
export function isWrapped(candidate: unknown): boolean {
  return typeof candidate === 'function' && (candidate as any)[WRAPPED] != null;
}

/**
 * Wraps `original` so each call is reported through `bridge`. Everything that reports sits in
 * `try/catch`: a failure there is silent and the call goes on. A wrapper is returned unchanged.
 */
export function wrapWithBridge<F extends AnyFetch>(original: F, bridge: FetchBridge): F {
  if (isWrapped(original)) return original;
  const wrapped = function (this: unknown, ...args: unknown[]) {
    let id: string | null = null;
    try {
      const url = recordableUrl(args[0]);
      if (url != null) {
        idCount += 1;
        id = `${idPrefix}${idCount}`;
        bridge.begin(id, methodOf(args), url);
      }
    } catch {
      id = null;
    }
    let result: any;
    try {
      result = original.apply(this, args);
    } catch (e) {
      finish(id, bridge, 'network_error', 0);
      throw e;
    }
    if (id !== null && result != null && typeof result.then === 'function') {
      const callId = id;
      // Records the outcome, then hands back the same `Response` or rethrows the same error object.
      // Returning this derived promise (not `result`) keeps an unhandled rejection unhandled: attaching
      // handlers to `result` and returning it would mark the app's own promise as handled.
      try {
        return result.then(
          (response: any) => {
            const status = response?.status;
            finish(callId, bridge, 'response', typeof status === 'number' ? status : 0);
            return response;
          },
          (error: unknown) => {
            finish(callId, bridge, signalOf(args)?.aborted === true ? 'cancelled' : 'network_error', 0);
            throw error;
          },
        );
      } catch {
        // then() itself failed: the caller gets the original result, nothing is reported
      }
    }
    return result;
  } as unknown as F;
  Object.defineProperty(wrapped, WRAPPED, { value: original, enumerable: false, configurable: false });
  if ((original as any)[EXPO_BUILTIN] === true) {
    Object.defineProperty(wrapped, EXPO_BUILTIN, { value: true, enumerable: false, configurable: false });
  }
  return wrapped;
}

function finish(id: string | null, bridge: FetchBridge, outcome: FetchOutcome, status: number): void {
  if (id === null) return;
  try {
    bridge.end(id, outcome, status);
  } catch {
    // never throws into the app
  }
}

export interface InstallOptions {
  platform: string;
  /** The object that holds `fetch` (`globalThis`). */
  target: { fetch?: unknown };
  /** Null where the native module is missing or lacks the methods (an older native build). */
  bridge: FetchBridge | null;
  /** `captureNetwork` is not `false`. */
  captureNetwork: boolean;
}

/**
 * Called by `Tugboat.start`. Wraps the global `fetch` when this is iOS, `captureNetwork` is on and the
 * global is Expo's `fetch`; otherwise leaves it alone (a bare app, Android, `EXPO_PUBLIC_USE_RN_FETCH`,
 * where React Native's native recorder already sees the call). Idempotent: a second start, Fast Refresh
 * or a reload never wraps twice. `captureNetwork: false` takes our own wrapper off again. Never throws.
 * Returns whether the global is wrapped now.
 */
export function installExpoFetchRecording(options: InstallOptions): boolean {
  try {
    const { platform, target, bridge, captureNetwork } = options;
    if (platform !== 'ios') return false;
    const current = target.fetch;
    if (!captureNetwork || bridge == null) {
      removeExpoFetchRecording(target);
      return false;
    }
    if (isWrapped(current)) return true;
    if (typeof current !== 'function' || !isExpoFetch(current)) return false;
    target.fetch = wrapWithBridge(current as AnyFetch, bridge);
    return true;
  } catch {
    return false;
  }
}

/** Puts the original `fetch` back, only when the global is still a wrapper made here. Never throws. */
export function removeExpoFetchRecording(target: { fetch?: unknown }): void {
  try {
    const current = target.fetch;
    if (isWrapped(current)) target.fetch = (current as any)[WRAPPED];
  } catch {
    // never throws into the app
  }
}

/**
 * `Tugboat.wrapFetch`: for `import { fetch } from 'expo/fetch'`, which the global wrapper never sees.
 * On Android, for a function already wrapped, and for React Native's own `fetch` (the global when
 * `EXPO_PUBLIC_USE_RN_FETCH` is set, recorded natively already) it returns its argument unchanged.
 */
export function wrapDirectFetch<F extends AnyFetch>(
  candidate: F,
  platform: string,
  target: { fetch?: unknown },
  bridge: FetchBridge | null,
): F {
  try {
    if (platform !== 'ios' || bridge == null || typeof candidate !== 'function') return candidate;
    if (isWrapped(candidate)) return candidate;
    // React Native's `fetch` is the global and has no Expo mark.
    if (candidate === (target.fetch as unknown) && !isExpoFetch(candidate)) return candidate;
    return wrapWithBridge(candidate, bridge);
  } catch {
    return candidate;
  }
}
