import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  bridgeableProperties,
  exceptionsOf,
  firstLines,
  installErrorHooks,
  parseErrorTracking,
  rawStack,
} from './errorTracking.ts';
import type { ErrorTrackingOptions, HookRecorder, RejectionTrackingOptions } from './errorTracking.ts';

const HERMES_STACK =
  'TypeError: card 4242 declined\n' +
  '    at pay (address at index.android.bundle:1:2345)\n' +
  '    at onPress (address at index.android.bundle:1:999)';

function hermesError(name: string, message: string, cause?: unknown): Error {
  const error = new Error(message, cause === undefined ? undefined : { cause });
  error.name = name;
  error.stack = `${name}: ${message}\n    at ${name.toLowerCase()} (address at index.android.bundle:1:10)`;
  return error;
}

// --- captureException's parts --------------------------------------------------------------------

test('an Error is its name, message and stack without the header line', () => {
  const error = new TypeError('card 4242 declined');
  error.stack = HERMES_STACK;
  assert.deepEqual(exceptionsOf(error, false), [
    {
      type: 'TypeError',
      value: 'card 4242 declined',
      stack:
        '    at pay (address at index.android.bundle:1:2345)\n' +
        '    at onPress (address at index.android.bundle:1:999)',
    },
  ]);
});

test('messages drop sends no message, and the stack does not carry it in its header', () => {
  const error = new TypeError('card 4242 declined');
  error.stack = HERMES_STACK;
  const parts = exceptionsOf(error, true);
  assert.equal(parts[0].value, undefined);
  assert.equal(JSON.stringify(parts).includes('4242'), false);
});

test('a multi-line message is all header', () => {
  const stack = 'Error: line one\nline two\n    at f (index.bundle:1:2)';
  assert.equal(rawStack(stack, 'Error', 'line one\nline two'), '    at f (index.bundle:1:2)');
});

test('a JavaScriptCore stack has no header and is kept whole', () => {
  assert.equal(rawStack('pay@index.bundle:1:2\nglobal code@index.bundle:3:4', 'Error', 'x'), 'pay@index.bundle:1:2\nglobal code@index.bundle:3:4');
});

test('a stack that is only the header is no stack', () => {
  const error = new Error('boom');
  error.stack = 'Error: boom';
  assert.deepEqual(exceptionsOf(error, false), [{ type: 'Error', value: 'boom' }]);
});

test('error.cause chains are walked, each with its own stack', () => {
  const root = hermesError('NetworkError', 'timeout');
  const middle = hermesError('FetchError', 'fetch failed', root);
  const top = hermesError('CheckoutError', 'checkout failed', middle);
  const parts = exceptionsOf(top, false);
  assert.deepEqual(
    parts.map(p => [p.type, p.value]),
    [
      ['CheckoutError', 'checkout failed'],
      ['FetchError', 'fetch failed'],
      ['NetworkError', 'timeout'],
    ],
  );
  assert.equal(parts[2].stack, '    at networkerror (address at index.android.bundle:1:10)');
});

test('a cause cycle stops the walk', () => {
  const a = new Error('a') as Error & { cause?: unknown };
  const b = new Error('b', { cause: a });
  a.cause = b;
  assert.deepEqual(exceptionsOf(a, false).map(p => p.value), ['a', 'b']);
});

test('the walk sends 11 entries so native counts the cut', () => {
  let error: unknown = new Error('e0');
  for (let i = 1; i < 30; i++) error = new Error(`e${i}`, { cause: error });
  assert.equal(exceptionsOf(error, false).length, 11);
});

test('a non-Error cause is an entry of type Error', () => {
  const error = new Error('wrapped', { cause: 'socket closed' });
  assert.deepEqual(exceptionsOf(error, false).slice(1), [{ type: 'Error', value: 'socket closed' }]);
});

test('a thrown string, undefined or plain object is type Error with the value as text', () => {
  assert.deepEqual(exceptionsOf('boom', false), [{ type: 'Error', value: 'boom' }]);
  assert.deepEqual(exceptionsOf(undefined, false), [{ type: 'Error', value: 'undefined' }]);
  assert.deepEqual(exceptionsOf({ code: 42, reason: 'x' }, false), [{ type: 'Error', value: 'Object with keys: code, reason' }]);
  assert.deepEqual(exceptionsOf({ code: 42 }, true), [{ type: 'Error' }]);
});

test('an error-like object without a name takes its constructor name', () => {
  class ApiFailure {
    message = 'bad gateway';
  }
  assert.deepEqual(exceptionsOf(new ApiFailure(), false), [{ type: 'ApiFailure', value: 'bad gateway' }]);
});

test('getters that throw never throw out', () => {
  const hostile = {
    get name(): string {
      throw new Error('name');
    },
    get message(): string {
      return 'still here';
    },
    get stack(): string {
      throw new Error('stack');
    },
    get cause(): unknown {
      throw new Error('cause');
    },
  };
  assert.deepEqual(exceptionsOf(hostile, false), [{ type: 'Object', value: 'still here' }]);
});

test('a message is sent cut to 1025 units and a stack to 129 lines', () => {
  const error = new Error('m'.repeat(5000));
  error.stack = Array.from({ length: 300 }, (_, i) => `    at f${i} (index.bundle:1:${i})`).join('\n');
  const [part] = exceptionsOf(error, false);
  assert.equal(part.value?.length, 1025);
  assert.equal(part.stack?.split('\n').length, 130); // 129 lines and the empty rest after the last \n
  assert.equal(firstLines('a\nb\nc', 5), 'a\nb\nc');
  assert.equal(firstLines('a\nb\nc', 1), 'a\n');
});

test('properties keep JSON-like values and leave out what the bridge cannot carry', () => {
  const cyclic: Record<string, unknown> = { name: 'loop' };
  cyclic.self = cyclic;
  assert.deepEqual(
    bridgeableProperties({
      orderId: 'o-1',
      total: 12.5,
      ok: false,
      nothing: null,
      when: new Date(0),
      tags: ['a', undefined, 1],
      fn: () => 1,
      missing: undefined,
      nan: NaN,
      cyclic,
    }),
    {
      orderId: 'o-1',
      total: 12.5,
      ok: false,
      nothing: null,
      when: '1970-01-01T00:00:00.000Z',
      tags: ['a', 1],
      cyclic: { name: 'loop' },
    },
  );
  assert.equal(bridgeableProperties(undefined), undefined);
  assert.equal(bridgeableProperties(['not', 'a', 'map']), undefined);
  assert.equal(bridgeableProperties('text'), undefined);
});

// --- config ----------------------------------------------------------------------------------------

test('error tracking is off unless set, and only a boolean true turns a hook on', () => {
  assert.equal(parseErrorTracking(undefined).options, null, 'not set: off, nothing is recorded');
  assert.equal(parseErrorTracking(null).options, null);
  assert.equal(parseErrorTracking('yes').options, null);
  assert.deepEqual(parseErrorTracking({}).options, {
    autocapture: { uncaughtExceptions: false, unhandledRejections: false },
    messages: 'keep',
  });
  assert.deepEqual(
    parseErrorTracking({ autocapture: { uncaughtExceptions: 'yes', unhandledRejections: true }, buildId: ' ota-7 ' }).options,
    { autocapture: { uncaughtExceptions: false, unhandledRejections: true }, messages: 'keep', buildId: 'ota-7' },
  );
});

test('an unknown messages value drops messages with a warning', () => {
  const checked = parseErrorTracking({ messages: 'Drop' });
  assert.equal(checked.options?.messages, 'drop');
  assert.match(checked.warning ?? '', /must be 'keep' or 'drop'/);
  assert.equal(parseErrorTracking({ messages: 'drop' }).warning, undefined);
});

// --- hooks -----------------------------------------------------------------------------------------

const ON: ErrorTrackingOptions = {
  autocapture: { uncaughtExceptions: true, unhandledRejections: true },
  messages: 'keep',
};

function fakeRuntime() {
  const calls: string[] = [];
  let handler: ((error: unknown, isFatal?: boolean) => void) | null = (error, isFatal) => {
    calls.push(`previous:${String((error as Error).message)}:${isFatal}`);
  };
  let tracker: RejectionTrackingOptions | null = null;
  const target: Record<string, unknown> = {
    ErrorUtils: {
      getGlobalHandler: () => handler,
      setGlobalHandler: (next: typeof handler) => {
        handler = next;
      },
    },
    HermesInternal: {
      enablePromiseRejectionTracker: (options: RejectionTrackingOptions) => {
        tracker = options;
      },
    },
  };
  return {
    target,
    calls,
    throwGlobal: (error: unknown, isFatal: boolean) => handler?.(error, isFatal),
    reject: (id: number, rejection: unknown) => tracker?.onUnhandled?.(id, rejection),
    handled: (id: number) => tracker?.onHandled?.(id),
  };
}

function recorder(calls: string[]): HookRecorder {
  return (error, fatal, mechanism) => calls.push(`record:${mechanism}:${fatal}:${String((error as Error)?.message ?? error)}`);
}

test('the global handler records first, then calls the handler installed before it', () => {
  const runtime = fakeRuntime();
  const installed = installErrorHooks({
    target: runtime.target,
    options: ON,
    record: recorder(runtime.calls),
    previousRejectionTracking: () => null,
    warn: () => assert.fail('no warning'),
  });
  assert.deepEqual(installed, { globalHandler: true, rejectionTracker: true });
  runtime.throwGlobal(new Error('render failed'), true);
  runtime.throwGlobal(new Error('soft'), false);
  assert.deepEqual(runtime.calls, [
    'record:js_global:true:render failed',
    'previous:render failed:true',
    'record:js_global:false:soft',
    'previous:soft:false',
  ]);
});

test('a recorder that throws never stops the previous handler', () => {
  const runtime = fakeRuntime();
  installErrorHooks({
    target: runtime.target,
    options: ON,
    record: () => {
      throw new Error('native failed');
    },
    previousRejectionTracking: () => null,
    warn: () => {},
  });
  runtime.throwGlobal(new Error('x'), true);
  assert.deepEqual(runtime.calls, ['previous:x:true']);
});

test('the previous handler still throws as before', () => {
  const runtime = fakeRuntime();
  (runtime.target.ErrorUtils as { setGlobalHandler: (h: unknown) => void }).setGlobalHandler(() => {
    throw new Error('rethrown');
  });
  installErrorHooks({ target: runtime.target, options: ON, record: () => {}, previousRejectionTracking: () => null, warn: () => {} });
  assert.throws(() => runtime.throwGlobal(new Error('x'), true), /rethrown/);
});

test('unhandled rejections are recorded, then React Native’s own tracker runs', () => {
  const runtime = fakeRuntime();
  installErrorHooks({
    target: runtime.target,
    options: ON,
    record: recorder(runtime.calls),
    previousRejectionTracking: () => ({
      onUnhandled: (id, rejection) => runtime.calls.push(`rn-unhandled:${id}:${String((rejection as Error).message)}`),
      onHandled: id => runtime.calls.push(`rn-handled:${id}`),
    }),
    warn: () => {},
  });
  runtime.reject(3, new Error('fetch failed'));
  runtime.handled(3);
  assert.deepEqual(runtime.calls, ['record:unhandled_rejection:false:fetch failed', 'rn-unhandled:3:fetch failed', 'rn-handled:3']);
});

test('a second install does not chain twice, and a later config turns a hook off', () => {
  const runtime = fakeRuntime();
  const input = { target: runtime.target, record: recorder(runtime.calls), previousRejectionTracking: () => null, warn: () => {} };
  installErrorHooks({ ...input, options: ON });
  const second = installErrorHooks({ ...input, options: ON });
  assert.deepEqual(second, { globalHandler: false, rejectionTracker: false });
  runtime.throwGlobal(new Error('once'), false);
  assert.deepEqual(runtime.calls, ['record:js_global:false:once', 'previous:once:false']);

  runtime.calls.length = 0;
  installErrorHooks({ ...input, options: { ...ON, autocapture: { uncaughtExceptions: false, unhandledRejections: false } } });
  runtime.throwGlobal(new Error('off'), false);
  runtime.reject(1, new Error('off'));
  assert.deepEqual(runtime.calls, ['previous:off:false']);
});

test('nothing is hooked while autocapture is off', () => {
  const runtime = fakeRuntime();
  const before = (runtime.target.ErrorUtils as { getGlobalHandler: () => unknown }).getGlobalHandler();
  const installed = installErrorHooks({
    target: runtime.target,
    options: { autocapture: { uncaughtExceptions: false, unhandledRejections: false }, messages: 'keep' },
    record: () => assert.fail('no record'),
    previousRejectionTracking: () => assert.fail('not asked'),
    warn: () => assert.fail('no warning'),
  });
  assert.deepEqual(installed, { globalHandler: false, rejectionTracker: false });
  assert.equal((runtime.target.ErrorUtils as { getGlobalHandler: () => unknown }).getGlobalHandler(), before);
});

test('an error thrown while recording is not recorded again', () => {
  const runtime = fakeRuntime();
  let depth = 0;
  installErrorHooks({
    target: runtime.target,
    options: ON,
    record: () => {
      depth++;
      runtime.throwGlobal(new Error('inner'), false);
    },
    previousRejectionTracking: () => null,
    warn: () => {},
  });
  runtime.throwGlobal(new Error('outer'), false);
  assert.equal(depth, 1);
  assert.deepEqual(runtime.calls, ['previous:inner:false', 'previous:outer:false']);
});

test('without Hermes, rejections are not hooked, with one warning', () => {
  const runtime = fakeRuntime();
  delete runtime.target.HermesInternal;
  const warnings: string[] = [];
  const installed = installErrorHooks({
    target: runtime.target,
    options: ON,
    record: () => {},
    previousRejectionTracking: () => null,
    warn: m => warnings.push(m),
  });
  assert.deepEqual(installed, { globalHandler: true, rejectionTracker: false });
  assert.equal(warnings.length, 1);
  assert.match(warnings[0], /needs Hermes/);
});
