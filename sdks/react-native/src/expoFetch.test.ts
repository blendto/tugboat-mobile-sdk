import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  installExpoFetchRecording,
  isExpoFetch,
  recordableUrl,
  removeExpoFetchRecording,
  wrapDirectFetch,
  wrapWithBridge,
} from './expoFetch.ts';
import type { FetchBridge } from './expoFetch.ts';

const EXPO_BUILTIN = Symbol.for('expo.builtin');

function recorder() {
  const events: unknown[][] = [];
  const bridge: FetchBridge = {
    begin: (...a) => events.push(['begin', ...a]),
    end: (...a) => events.push(['end', ...a]),
  };
  return { events, bridge };
}

function expoFetchOf(impl: (...args: any[]) => any) {
  const fn = (...args: any[]) => impl(...args);
  Object.defineProperty(fn, EXPO_BUILTIN, { value: true });
  return fn;
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

// ---- item 5: the route is path only

test('only scheme, host and path survive: no query, fragment or user info', () => {
  assert.equal(recordableUrl('https://api.example.com/orders/1?token=abc&x=1#frag'), 'https://api.example.com/orders/1');
  assert.equal(recordableUrl('HTTPS://user:pw@api.example.com:8443/a?b'), 'https://api.example.com:8443/a');
  assert.equal(recordableUrl('https://api.example.com?q=1'), 'https://api.example.com');
  assert.equal(recordableUrl(new URL('https://a.test/p?q=1')), 'https://a.test/p');
  assert.equal(recordableUrl({ url: 'https://a.test/req?q=1' }), 'https://a.test/req');
});

test('a target that is not an absolute http(s) URL is not recorded', () => {
  for (const bad of ['/relative', 'file:///x', 'data:text/plain,hi', '', null, undefined, 3, 'https://']) {
    assert.equal(recordableUrl(bad), null, String(bad));
  }
});

test('the wrapper never sends a query across the bridge', async () => {
  const { events, bridge } = recorder();
  const f = wrapWithBridge(async () => ({ status: 200 }), bridge);
  await f('https://api.example.com/orders?secret=1', { method: 'post' });
  await settle();
  assert.deepEqual(events[0].slice(0, 1), ['begin']);
  assert.equal(events[0][2], 'POST');
  assert.equal(events[0][3], 'https://api.example.com/orders');
  assert.ok(!JSON.stringify(events).includes('secret'));
});

// ---- item 4: the request is not touched

test('a fire-and-forget rejecting fetch still reaches the unhandled-rejection tracker', async () => {
  const { events, bridge } = recorder();
  const error = new Error('offline');
  const f = wrapWithBridge(() => Promise.reject(error), bridge);
  const seen: unknown[] = [];
  const listener = (reason: unknown) => seen.push(reason);
  const saved = process.listeners('unhandledRejection');
  process.removeAllListeners('unhandledRejection');
  process.on('unhandledRejection', listener);
  try {
    f('https://a.test/x'); // no then, catch or await
    await settle();
    await settle();
  } finally {
    process.removeListener('unhandledRejection', listener);
    for (const l of saved) process.on('unhandledRejection', l as (...a: any[]) => void);
  }
  assert.equal(seen.length, 1);
  assert.equal(seen[0], error);
  assert.equal(events[1][2], 'network_error');
});

test('the path goes to native whole, so networkRoutes and networkUnmatchedRoutes apply to it there', () => {
  const { events, bridge } = recorder();
  const f = wrapWithBridge(() => Promise.resolve({ status: 200 }), bridge);
  f('https://a.test/orders/123?x=1');
  // No pattern is applied in JavaScript: native `route(of:)` maps `/orders/123` to `/orders/:id` or drops it.
  assert.equal(events[0][3], 'https://a.test/orders/123');
});

test('arguments and this pass through; the caller gets the same Response from a derived promise', async () => {
  const { bridge } = recorder();
  const response = { status: 200, clone: () => assert.fail('clone must not be called'), body: {} };
  const seen: unknown[] = [];
  const promise = Promise.resolve(response);
  const original = function (this: unknown, ...args: unknown[]) {
    seen.push(this, ...args);
    return promise;
  };
  const f = wrapWithBridge(original, bridge);
  const init = { method: 'GET', headers: { a: 'b' } };
  const owner = {};
  const result = f.call(owner, 'https://a.test/x', init);
  assert.notEqual(result, promise); // derived promise: the app's promise is not marked handled
  assert.equal(await result, response); // but it is the same Response object
  assert.deepEqual(seen, [owner, 'https://a.test/x', init]);
  assert.deepEqual(init, { method: 'GET', headers: { a: 'b' } });
});

test('a rejection reaches the caller as the same error', async () => {
  const { bridge } = recorder();
  const error = new Error('offline');
  const f = wrapWithBridge(() => Promise.reject(error), bridge);
  await assert.rejects(f('https://a.test/x'), (e) => e === error);
});

test('a synchronous throw is rethrown and recorded as a network error', () => {
  const { events, bridge } = recorder();
  const error = new Error('sync');
  const f = wrapWithBridge(() => {
    throw error;
  }, bridge);
  assert.throws(() => f('https://a.test/x'), (e) => e === error);
  assert.equal(events[1][2], 'network_error');
});

test('a bridge that throws never changes the call', async () => {
  const bridge: FetchBridge = {
    begin: () => {
      throw new Error('bridge begin');
    },
    end: () => {
      throw new Error('bridge end');
    },
  };
  const response = { status: 204 };
  const f = wrapWithBridge(async () => response, bridge);
  assert.equal(await f('https://a.test/x'), response);
  await settle();
});

test('a function that does not return a promise is passed through', () => {
  const { bridge } = recorder();
  const f = wrapWithBridge((() => 7) as any, bridge);
  assert.equal(f('https://a.test/x'), 7);
});

// ---- item 6: outcomes

test('a resolved fetch is one response event with the status', async () => {
  const { events, bridge } = recorder();
  const f = wrapWithBridge(async () => ({ status: 503 }), bridge);
  await f('https://a.test/x');
  await settle();
  assert.equal(events.length, 2);
  assert.deepEqual(events[1].slice(0, 1), ['end']);
  assert.deepEqual(events[1].slice(2), ['response', 503]);
  assert.equal(events[0][1], events[1][1], 'begin and end share the id');
});

test('a rejected fetch is network_error', async () => {
  const { events, bridge } = recorder();
  const f = wrapWithBridge(() => Promise.reject(new Error('offline')), bridge);
  await f('https://a.test/x').catch(() => {});
  await settle();
  assert.deepEqual(events[1].slice(2), ['network_error', 0]);
});

test('a fetch aborted through its signal is cancelled', async () => {
  const { events, bridge } = recorder();
  const controller = new AbortController();
  const f = wrapWithBridge(
    () =>
      new Promise((_, reject) => {
        controller.signal.addEventListener('abort', () => reject(new Error('The operation was aborted.')));
      }),
    bridge,
  );
  const pending = f('https://a.test/x', { signal: controller.signal });
  controller.abort();
  await pending.catch(() => {});
  await settle();
  assert.deepEqual(events[1].slice(2), ['cancelled', 0]);
});

test('a signal on a Request-like input also marks a cancellation', async () => {
  const { events, bridge } = recorder();
  const request = { url: 'https://a.test/r', method: 'put', signal: { aborted: true } };
  const f = wrapWithBridge(() => Promise.reject(new Error('aborted')), bridge);
  await f(request).catch(() => {});
  await settle();
  assert.equal(events[0][2], 'PUT');
  assert.deepEqual(events[1].slice(2), ['cancelled', 0]);
});

test('one fetch call is one begin and one end', async () => {
  const { events, bridge } = recorder();
  const f = wrapWithBridge(async () => ({ status: 200 }), bridge);
  await f('https://a.test/x');
  await settle();
  assert.deepEqual(events.map((e) => e[0]), ['begin', 'end']);
});

test('a URL that cannot be recorded makes no bridge call', async () => {
  const { events, bridge } = recorder();
  const f = wrapWithBridge(async () => ({ status: 200 }), bridge);
  await f('/relative');
  await settle();
  assert.deepEqual(events, []);
});

// ---- items 1 to 3: where it installs, detection, idempotence

test('installs on iOS over an Expo fetch, and the global then records', async () => {
  const { events, bridge } = recorder();
  const original = expoFetchOf(async () => ({ status: 200 }));
  const target: { fetch?: unknown } = { fetch: original };
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true }), true);
  assert.notEqual(target.fetch, original);
  assert.equal(isExpoFetch(target.fetch), true);
  await (target.fetch as any)('https://a.test/x?q=1');
  await settle();
  assert.equal(events.length, 2);
});

test('does nothing on Android', () => {
  const { bridge } = recorder();
  const original = expoFetchOf(async () => ({}));
  const target: { fetch?: unknown } = { fetch: original };
  assert.equal(installExpoFetchRecording({ platform: 'android', target, bridge, captureNetwork: true }), false);
  assert.equal(target.fetch, original);
});

test('does nothing with captureNetwork false', () => {
  const { bridge } = recorder();
  const original = expoFetchOf(async () => ({}));
  const target: { fetch?: unknown } = { fetch: original };
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: false }), false);
  assert.equal(target.fetch, original);
});

test("React Native's own fetch (EXPO_PUBLIC_USE_RN_FETCH=1, or a bare app) is not wrapped", () => {
  const { bridge } = recorder();
  const rnFetch = async () => ({ status: 200 }); // no Expo mark
  const target: { fetch?: unknown } = { fetch: rnFetch };
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true }), false);
  assert.equal(target.fetch, rnFetch);
});

test('no global fetch at all (a bare environment) is left alone', () => {
  const { bridge } = recorder();
  const target: { fetch?: unknown } = {};
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true }), false);
  assert.equal('fetch' in target, false);
});

test('a native module without the methods installs nothing', () => {
  const original = expoFetchOf(async () => ({}));
  const target: { fetch?: unknown } = { fetch: original };
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge: null, captureNetwork: true }), false);
  assert.equal(target.fetch, original);
});

test('a second start, Fast Refresh or reload never wraps twice', async () => {
  const { events, bridge } = recorder();
  const target: { fetch?: unknown } = { fetch: expoFetchOf(async () => ({ status: 200 })) };
  installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true });
  const first = target.fetch;
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true }), true);
  assert.equal(target.fetch, first);
  await (target.fetch as any)('https://a.test/x');
  await settle();
  assert.deepEqual(events.map((e) => e[0]), ['begin', 'end']);
});

test('stop restores the original only while the global is still our wrapper', () => {
  const { bridge } = recorder();
  const original = expoFetchOf(async () => ({}));
  const target: { fetch?: unknown } = { fetch: original };
  installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true });
  removeExpoFetchRecording(target);
  assert.equal(target.fetch, original);

  installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true });
  const someoneElses = async () => ({});
  target.fetch = someoneElses;
  removeExpoFetchRecording(target);
  assert.equal(target.fetch, someoneElses);
});

test('a later start with captureNetwork false takes our wrapper off', () => {
  const { bridge } = recorder();
  const original = expoFetchOf(async () => ({}));
  const target: { fetch?: unknown } = { fetch: original };
  installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true });
  installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: false });
  assert.equal(target.fetch, original);
});

test('a lazy global (Expo installs it as a getter) is read once and wrapped', async () => {
  const { events, bridge } = recorder();
  const lazy = expoFetchOf(async () => ({ status: 200 }));
  const target: { fetch?: unknown } = {};
  let reads = 0;
  let value: unknown;
  let set = false;
  Object.defineProperty(target, 'fetch', {
    configurable: true,
    enumerable: true,
    get() {
      reads += 1;
      return set ? value : lazy;
    },
    set(v) {
      value = v;
      set = true;
    },
  });
  assert.equal(installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true }), true);
  await (target.fetch as any)('https://a.test/x');
  await settle();
  assert.ok(reads >= 1);
  assert.equal(events.length, 2);
});

// ---- item 8: the direct-import helper

test('wrapFetch records a direct import once on iOS', async () => {
  const { events, bridge } = recorder();
  const direct = async () => ({ status: 201 });
  const target: { fetch?: unknown } = { fetch: expoFetchOf(async () => ({})) };
  const wrapped = wrapDirectFetch(direct, 'ios', target, bridge);
  assert.notEqual(wrapped, direct);
  await wrapped('https://a.test/x?q=1');
  await settle();
  assert.deepEqual(events.map((e) => e[0]), ['begin', 'end']);
  assert.equal(events[0][3], 'https://a.test/x');
});

test('wrapFetch is a pass-through on Android', () => {
  const { bridge } = recorder();
  const direct = async () => ({});
  assert.equal(wrapDirectFetch(direct, 'android', {}, bridge), direct);
});

test('wrapFetch returns a wrapper as is, so it never records twice', () => {
  const { bridge } = recorder();
  const once = wrapDirectFetch(async () => ({}), 'ios', {}, bridge);
  assert.equal(wrapDirectFetch(once, 'ios', {}, bridge), once);
});

test("wrapFetch returns React Native's own fetch (the unmarked global) unchanged", () => {
  const { bridge } = recorder();
  const rnFetch = async () => ({});
  assert.equal(wrapDirectFetch(rnFetch, 'ios', { fetch: rnFetch }, bridge), rnFetch);
});

test('wrapFetch of the already wrapped global returns it, and of the raw Expo fetch wraps it', () => {
  const { bridge } = recorder();
  const raw = expoFetchOf(async () => ({}));
  const target: { fetch?: unknown } = { fetch: raw };
  installExpoFetchRecording({ platform: 'ios', target, bridge, captureNetwork: true });
  assert.equal(wrapDirectFetch(target.fetch as any, 'ios', target, bridge), target.fetch);
  assert.notEqual(wrapDirectFetch(raw, 'ios', target, bridge), raw);
});

test('wrapFetch passes anything that is not a function through', () => {
  const { bridge } = recorder();
  assert.equal(wrapDirectFetch(undefined as any, 'ios', {}, bridge), undefined);
});

test('wrapFetch without a native module returns its argument', () => {
  const direct = async () => ({});
  assert.equal(wrapDirectFetch(direct, 'ios', {}, null), direct);
});
