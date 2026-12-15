// Error tracking (BLE-658): JavaScript errors as `error` evidence events. JavaScript reads the error
// into plain parts (type, message, raw stack, causes) and native records them through the session
// engine (`evidence.error`), as `Tugboat.captureException` does on Android and iOS. Nothing here
// imports React Native, so it runs under `node --test`.

/**
 * `errorTracking` in `TugboatConfig`. Not set (the default), error tracking is off and nothing is
 * recorded, `Tugboat.captureException` included. Set, `captureException` records; every automatic
 * hook is still off by default.
 */
export interface TugboatErrorTrackingConfig {
  autocapture?: {
    /**
     * Default false. Chains `ErrorUtils.setGlobalHandler`: an uncaught JavaScript error is recorded
     * (mechanism `js_global`, not handled; `level: fatal` when React Native reports it as fatal),
     * then the handler installed before Tugboat's runs, so the app behaves exactly as before. Also
     * turns on the native SDK's uncaught exception capture (Android `Thread` uncaught exceptions,
     * iOS `NSException`s).
     */
    uncaughtExceptions?: boolean;
    /**
     * Default false. Records unhandled promise rejections (mechanism `unhandled_rejection`, not
     * handled, `level: error`) through Hermes' rejection tracker, then calls React Native's own
     * tracker (the development warning), so nothing changes for the app. Hermes only.
     */
    unhandledRejections?: boolean;
  };
  /**
   * `'keep'` (default): each message is sent, cut to 1024 UTF-16 units. `'drop'`: no message leaves
   * JavaScript (messages can hold user data). Any other value is `'drop'`, with one warning.
   */
  messages?: 'keep' | 'drop';
  /**
   * The id JavaScript stacks are symbolicated against later (the source map they need). Default:
   * `<appId>@<version>+<buildNumber>` of `app` (the native defaults when unset), for example
   * `com.example.shop@2.4.0+240`. Pass your own when the JavaScript bundle can change without a new
   * native build (an over-the-air update id), and upload the bundle's source map under it.
   */
  buildId?: string;
}

/** What JavaScript sends native for `errorTracking`: every field checked. */
export interface ErrorTrackingOptions {
  autocapture: { uncaughtExceptions: boolean; unhandledRejections: boolean };
  messages: 'keep' | 'drop';
  buildId?: string;
}

export const ERROR_TRACKING_OFF: ErrorTrackingOptions = {
  autocapture: { uncaughtExceptions: false, unhandledRejections: false },
  messages: 'keep',
};

/**
 * The checked options and, for a `messages` value that is neither `'keep'` nor `'drop'`, a warning.
 * `options` is null when `errorTracking` is not set (or not an object): error tracking is off.
 */
export function parseErrorTracking(raw: unknown): { options: ErrorTrackingOptions | null; warning?: string } {
  if (raw == null || typeof raw !== 'object') return { options: null };
  const config = raw as Record<string, unknown>;
  const autocapture = (config.autocapture ?? {}) as Record<string, unknown>;
  const options: ErrorTrackingOptions = {
    autocapture: {
      // Only a boolean `true` turns a hook on.
      uncaughtExceptions: typeof autocapture === 'object' && autocapture?.uncaughtExceptions === true,
      unhandledRejections: typeof autocapture === 'object' && autocapture?.unhandledRejections === true,
    },
    messages: config.messages === undefined || config.messages === 'keep' ? 'keep' : 'drop',
  };
  if (typeof config.buildId === 'string' && config.buildId.trim() !== '') options.buildId = config.buildId.trim();
  const warning =
    config.messages !== undefined && config.messages !== 'keep' && config.messages !== 'drop'
      ? `[Tugboat] errorTracking.messages must be 'keep' or 'drop'; ${safeString(config.messages)} drops messages.`
      : undefined;
  return { options, warning };
}

/** One `exceptions` entry, before native bounds it. */
export interface ExceptionPart {
  type: string;
  value?: string;
  stack?: string;
}

/** The thrown value and its causes sent: native keeps 10 and counts the 11th as cut. */
export const MAX_EXCEPTIONS_SENT = 11;
/** Messages are sent cut to this many UTF-16 units (native keeps 1024). */
export const VALUE_UNITS_SENT = 1025;
/** Stacks are sent cut to this many lines (native keeps 128, then cuts bytes). */
export const STACK_LINES_SENT = 129;

/**
 * `error` and its `cause` chain as `exceptions` entries, the thrown one first, stopping at the 11th
 * entry or at a value already in the list (a cycle). Never throws, whatever the getters do.
 *
 * - An `Error`'s `type` is its `name` (`TypeError`), else its constructor's name, else `Error`; its
 *   `value` is its `message`.
 * - A thrown value that is not an object with a `name` or `message` (a string, `undefined`, a plain
 *   object) is type `Error`, with the value as text: the string itself, or `Object with keys: a, b`.
 * - `stack` is the runtime's own text (Hermes: `    at fn (address at index.android.bundle:1:234)`
 *   lines) without its header line, which repeats the type and the message (a dropped message must
 *   not ride along in the stack). Each cause carries its own stack, if it has one.
 * - Under `dropMessages` no `value` is sent.
 */
export function exceptionsOf(error: unknown, dropMessages: boolean): ExceptionPart[] {
  const out: ExceptionPart[] = [];
  const seen = new Set<unknown>();
  let current: unknown = error;
  let first = true;
  while (out.length < MAX_EXCEPTIONS_SENT) {
    if (!first && current == null) break;
    if (typeof current === 'object' && current !== null) {
      if (seen.has(current)) break;
      seen.add(current);
    }
    out.push(exceptionOf(current, dropMessages));
    first = false;
    if (typeof current !== 'object' || current === null) break;
    current = read(current, 'cause');
  }
  return out;
}

function exceptionOf(value: unknown, dropMessages: boolean): ExceptionPart {
  if (typeof value !== 'object' || value === null) {
    return withValue({ type: 'Error' }, describePrimitive(value), dropMessages);
  }
  const name = read(value, 'name');
  const message = read(value, 'message');
  const errorLike = typeof name === 'string' || typeof message === 'string';
  if (!errorLike) {
    return withValue({ type: 'Error' }, describeObject(value), dropMessages);
  }
  const type = nonEmpty(name) ?? nonEmpty(constructorName(value)) ?? 'Error';
  const part = withValue({ type }, typeof message === 'string' ? message : undefined, dropMessages);
  const stack = read(value, 'stack');
  if (typeof stack === 'string') {
    const raw = rawStack(stack, type, typeof message === 'string' ? message : '');
    if (raw !== '') part.stack = firstLines(raw, STACK_LINES_SENT);
  }
  return part;
}

function withValue(part: ExceptionPart, value: string | undefined, dropMessages: boolean): ExceptionPart {
  if (!dropMessages && value !== undefined && value !== '') {
    part.value = value.length > VALUE_UNITS_SENT ? value.slice(0, VALUE_UNITS_SENT) : value;
  }
  return part;
}

/**
 * The frames of `stack` without the header. Hermes and V8 start with `<name>: <message>` (the
 * message may span lines) and then `    at ...` frames: everything before the first frame line is
 * the header. JavaScriptCore has no header (`fn@file:1:2` lines); a stack that starts with the
 * header text anyway loses it.
 */
export function rawStack(stack: string, type: string, message: string): string {
  const header = message === '' ? type : `${type}: ${message}`;
  if (stack.startsWith(header)) {
    const rest = stack.slice(header.length);
    if (rest === '') return '';
    if (rest.startsWith('\n')) return rest.slice(1);
  }
  const frame = /^[ \t]*at[ \t]/m.exec(stack);
  return frame === null ? stack : stack.slice(frame.index);
}

/** Everything up to and including the `lines`th `\n`. */
export function firstLines(text: string, lines: number): string {
  let index = -1;
  for (let count = 0; count < lines; count++) {
    index = text.indexOf('\n', index + 1);
    if (index < 0) return text;
  }
  return text.slice(0, index + 1);
}

function describePrimitive(value: unknown): string {
  return safeString(value);
}

function describeObject(value: object): string {
  try {
    const keys = Object.keys(value).slice(0, 10);
    return keys.length === 0 ? 'Object with no keys' : `Object with keys: ${keys.join(', ')}`;
  } catch {
    return 'Object';
  }
}

function constructorName(value: object): unknown {
  try {
    return (value as { constructor?: { name?: unknown } }).constructor?.name;
  } catch {
    return undefined;
  }
}

function read(value: object, key: string): unknown {
  try {
    return (value as Record<string, unknown>)[key];
  } catch {
    return undefined;
  }
}

function nonEmpty(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim() !== '' ? value : undefined;
}

function safeString(value: unknown): string {
  try {
    return typeof value === 'symbol' ? value.toString() : String(value);
  } catch {
    return typeof value;
  }
}

/**
 * `properties` as a value the bridge can carry: plain objects, arrays, strings, finite numbers,
 * booleans and null, at most 8 levels deep. A function, symbol, `undefined`, a non-finite number, a
 * cycle, or a getter that throws is left out; a `Date` is its ISO text; any other object is copied by
 * its own enumerable keys. Native bounds the rest (64 keys, depth 4, string lengths).
 */
export function bridgeableProperties(properties: unknown): Record<string, unknown> | undefined {
  if (properties == null || typeof properties !== 'object' || Array.isArray(properties)) return undefined;
  const copy = bridgeable(properties, 0, new Set());
  return copy !== undefined && typeof copy === 'object' && copy !== null ? (copy as Record<string, unknown>) : undefined;
}

const MAX_DEPTH = 8;

function bridgeable(value: unknown, depth: number, ancestors: Set<object>): unknown {
  switch (typeof value) {
    case 'string':
    case 'boolean':
      return value;
    case 'number':
      return Number.isFinite(value) ? value : undefined;
    case 'bigint':
      return value.toString();
    case 'object':
      break;
    default:
      return undefined;
  }
  if (value === null) return null;
  if (value instanceof Date) {
    const time = value.getTime();
    return Number.isFinite(time) ? value.toISOString() : undefined;
  }
  if (depth >= MAX_DEPTH || ancestors.has(value)) return undefined;
  ancestors.add(value);
  try {
    if (Array.isArray(value)) {
      const out: unknown[] = [];
      for (const item of value) {
        const copy = bridgeable(item, depth + 1, ancestors);
        if (copy !== undefined) out.push(copy);
      }
      return out;
    }
    const out: Record<string, unknown> = {};
    for (const key of Object.keys(value)) {
      const copy = bridgeable(read(value, key), depth + 1, ancestors);
      if (copy !== undefined) out[key] = copy;
    }
    return out;
  } catch {
    return undefined;
  } finally {
    ancestors.delete(value);
  }
}

// --- Automatic capture -------------------------------------------------------------------------

/** How a hook records: the value thrown or rejected, `fatal`, and the mechanism type. */
export type HookRecorder = (error: unknown, fatal: boolean, mechanism: 'js_global' | 'unhandled_rejection') => void;

type GlobalHandler = (error: unknown, isFatal?: boolean) => void;

/** React Native's `ErrorUtils` (`global.ErrorUtils`). */
export interface ErrorUtilsLike {
  getGlobalHandler(): GlobalHandler | undefined | null;
  setGlobalHandler(handler: GlobalHandler): void;
}

/** Hermes' `HermesInternal`: one promise rejection tracker per runtime. */
export interface HermesLike {
  enablePromiseRejectionTracker?: (options: RejectionTrackingOptions) => void;
}

export interface RejectionTrackingOptions {
  allRejections?: boolean;
  onUnhandled?: (id: number, rejection: unknown) => void;
  onHandled?: (id: number, rejection?: unknown) => void;
}

/**
 * What the hooks of one JavaScript context share, kept on the global object so a second install
 * (a later `start`, or this module evaluated twice) never chains a second time. A reload makes a new
 * global object, and so new hooks for the new context.
 */
interface HookState {
  uncaught: boolean;
  rejections: boolean;
  record: HookRecorder;
  globalHandlerInstalled: boolean;
  rejectionTrackerInstalled: boolean;
  /** True while a hook records: an error thrown by recording itself is not recorded again. */
  recording: boolean;
}

const STATE_KEY = '__tugboatErrorHooks';

function stateOf(target: Record<string, unknown>, record: HookRecorder): HookState {
  let state = target[STATE_KEY] as HookState | undefined;
  if (state == null || typeof state !== 'object') {
    state = {
      uncaught: false,
      rejections: false,
      record,
      globalHandlerInstalled: false,
      rejectionTrackerInstalled: false,
      recording: false,
    };
    try {
      Object.defineProperty(target, STATE_KEY, { value: state, enumerable: false, configurable: true });
    } catch {
      target[STATE_KEY] = state;
    }
  }
  return state;
}

function guardedRecord(state: HookState, error: unknown, fatal: boolean, mechanism: 'js_global' | 'unhandled_rejection') {
  if (state.recording) return;
  state.recording = true;
  try {
    state.record(error, fatal, mechanism);
  } catch {
    // Recording never changes what happens to the error.
  } finally {
    state.recording = false;
  }
}

export interface InstallHooksInput {
  /** The global object (`globalThis`): `ErrorUtils`, `HermesInternal` and the hook state live on it. */
  target: Record<string, unknown>;
  options: ErrorTrackingOptions;
  record: HookRecorder;
  /**
   * The rejection tracker React Native installed itself (its development warning), which Hermes
   * cannot return: Tugboat's tracker calls it. Null: none (a release build).
   */
  previousRejectionTracking: () => RejectionTrackingOptions | null;
  warn: (message: string) => void;
}

/**
 * Turns the hooks `options` asks for on, and the others off. A hook is installed at most once per
 * JavaScript context and never removed: turned off, it only passes errors on. Never throws.
 */
export function installErrorHooks(input: InstallHooksInput): { globalHandler: boolean; rejectionTracker: boolean } {
  const result = { globalHandler: false, rejectionTracker: false };
  try {
    const state = stateOf(input.target, input.record);
    state.record = input.record;
    state.uncaught = input.options.autocapture.uncaughtExceptions;
    state.rejections = input.options.autocapture.unhandledRejections;
    if (state.uncaught && !state.globalHandlerInstalled) {
      result.globalHandler = installGlobalHandler(input.target, state, input.warn);
    }
    if (state.rejections && !state.rejectionTrackerInstalled) {
      result.rejectionTracker = installRejectionTracker(input, state);
    }
  } catch (e) {
    input.warn(`[Tugboat] errorTracking: installing the hooks failed: ${safeString(e)}`);
  }
  return result;
}

function installGlobalHandler(target: Record<string, unknown>, state: HookState, warn: (m: string) => void): boolean {
  const errorUtils = target.ErrorUtils as ErrorUtilsLike | undefined;
  if (
    errorUtils == null ||
    typeof errorUtils.getGlobalHandler !== 'function' ||
    typeof errorUtils.setGlobalHandler !== 'function'
  ) {
    warn('[Tugboat] errorTracking.autocapture.uncaughtExceptions: ErrorUtils is missing; uncaught errors are not recorded.');
    return false;
  }
  const previous = errorUtils.getGlobalHandler();
  const handler: GlobalHandler = (error, isFatal) => {
    // Recorded first: a fatal error's previous handler may end the process. Native writes it to disk
    // before this returns.
    if (state.uncaught) guardedRecord(state, error, isFatal === true, 'js_global');
    if (typeof previous === 'function') previous(error, isFatal);
  };
  errorUtils.setGlobalHandler(handler);
  state.globalHandlerInstalled = true;
  return true;
}

function installRejectionTracker(input: InstallHooksInput, state: HookState): boolean {
  const hermes = input.target.HermesInternal as HermesLike | undefined;
  if (hermes == null || typeof hermes.enablePromiseRejectionTracker !== 'function') {
    input.warn(
      '[Tugboat] errorTracking.autocapture.unhandledRejections needs Hermes; unhandled rejections are not recorded.',
    );
    return false;
  }
  let previous: RejectionTrackingOptions | null = null;
  try {
    previous = input.previousRejectionTracking();
  } catch {
    previous = null;
  }
  hermes.enablePromiseRejectionTracker({
    // React Native's own tracker tracks every rejection; so does this one, so its calls are unchanged.
    allRejections: true,
    onUnhandled: (id, rejection) => {
      if (state.rejections) guardedRecord(state, rejection, false, 'unhandled_rejection');
      previous?.onUnhandled?.(id, rejection);
    },
    onHandled: (id, rejection) => {
      previous?.onHandled?.(id, rejection);
    },
  });
  state.rejectionTrackerInstalled = true;
  return true;
}
