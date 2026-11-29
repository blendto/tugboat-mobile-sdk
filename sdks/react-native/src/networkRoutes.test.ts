import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { failClosedNetworkRoutes, isRefusedRoutePattern } from './networkRoutes.ts';

test('unset, null and well-formed options pass through unchanged', () => {
  for (const config of [
    {},
    { networkRoutes: null, networkUnmatchedRoutes: null },
    { networkRoutes: [], networkUnmatchedRoutes: 'path' },
    { networkRoutes: ['/orders/:id'], networkUnmatchedRoutes: 'drop' },
    { networkRoutes: ['/orders/:id/', '/', '/v1/items:batch'] }, // a trailing `/` is allowed
  ]) {
    const result = failClosedNetworkRoutes(config);
    assert.equal(result.config, config);
    assert.equal(result.warning, null);
  }
});

test('a refused pattern warns once, naming it, and turns unmatched paths to drop', () => {
  const result = failClosedNetworkRoutes({
    networkRoutes: ['/orders/:id', 'https://api.example.com/users/:id', '/orders/:id?x'],
    networkUnmatchedRoutes: 'path',
    other: 1,
  });
  assert.equal(result.config.networkUnmatchedRoutes, 'drop');
  assert.deepEqual(result.config.networkRoutes, ['/orders/:id', 'https://api.example.com/users/:id', '/orders/:id?x']);
  assert.equal(result.config.other, 1);
  assert.ok(result.warning!.includes('"https://api.example.com/users/:id"'), result.warning!);
  assert.ok(result.warning!.includes('"/orders/:id?x"'), result.warning!);
  assert.ok(!result.warning!.includes('"/orders/:id"'), result.warning!);
  assert.ok(result.warning!.includes('dropped'), result.warning!);
});

test('the refusal rules: what native refuses, and nothing native accepts', () => {
  for (const pattern of [
    '/a?b', '/a#b', '/a%20b', 'https://x/y', 'x.com/a', 'orders/:id', '', '/a//b', '/a/./b', '/a/../b',
    '//', '/:', '/:1id', '/:id-x', '/:id:x', '/a b', '/café', '/a[b]', '/{id}', '/a\\b', '/a\u0001b',
    '/' + 'a'.repeat(256),
  ]) {
    assert.equal(isRefusedRoutePattern(pattern), true, JSON.stringify(pattern));
  }
  for (const pattern of ['/', '/orders/:id', '/orders/:id/', '/v1/items:batch', '/a/:_b2', '/a@b/x', '/' + 'a'.repeat(255)]) {
    assert.equal(isRefusedRoutePattern(pattern), false, JSON.stringify(pattern));
  }
});

test('routes that are not an array of strings fail closed: no pattern, no unmatched path', () => {
  for (const routes of ['/orders/:id', { a: 1 }, 5, true, ['/orders/:id', 7], [null]]) {
    const result = failClosedNetworkRoutes({ networkRoutes: routes, other: 1 });
    assert.deepEqual(result.config.networkRoutes, []);
    assert.equal(result.config.networkUnmatchedRoutes, 'drop');
    assert.equal(result.config.other, 1);
    assert.ok(result.warning!.includes('networkRoutes'), result.warning!);
  }
});

test('an unmatched mode that is neither path nor drop drops, and keeps the patterns', () => {
  for (const mode of ['all', 'Drop', true, 0, {}]) {
    const result = failClosedNetworkRoutes({ networkRoutes: ['/orders/:id'], networkUnmatchedRoutes: mode });
    assert.deepEqual(result.config.networkRoutes, ['/orders/:id']);
    assert.equal(result.config.networkUnmatchedRoutes, 'drop');
    assert.ok(result.warning!.includes('networkUnmatchedRoutes'), result.warning!);
  }
});

test('both malformed give one warning naming both', () => {
  const result = failClosedNetworkRoutes({ networkRoutes: 'x', networkUnmatchedRoutes: 'y' });
  assert.ok(result.warning!.includes('networkRoutes') && result.warning!.includes('networkUnmatchedRoutes'));
});

// The JavaScript guard and the native matchers (RoutePatternsTest.kt, ReactNativeRoutesTests.swift) read the
// same cases: `warns` is exactly when JavaScript warns, and for a list of patterns, exactly when one is refused.
test('the warning agrees with the shared fixture on every case', () => {
  const fixture = JSON.parse(
    readFileSync(new URL('../../../conformance/network/route_patterns.json', import.meta.url), 'utf8'),
  );
  let warned = 0;
  for (const item of fixture.cases) {
    const config = { networkRoutes: item.networkRoutes, networkUnmatchedRoutes: item.networkUnmatchedRoutes };
    const result = failClosedNetworkRoutes(config);
    assert.equal(result.warning !== null, item.warns === true, item.name);
    if (result.warning !== null) {
      warned++;
      // Native refuses the same way: no unmatched path is recorded.
      assert.equal(result.config.networkUnmatchedRoutes, 'drop', item.name);
    }
    // Only a list of patterns, with no unmatched-mode problem, is decided by its patterns alone.
    if (Array.isArray(item.networkRoutes) && item.networkRoutes.every((p: unknown) => typeof p === 'string')
      && item.networkUnmatchedRoutes === undefined) {
      const refused = item.networkRoutes.some(isRefusedRoutePattern);
      assert.equal(refused, item.warns === true, item.name);
    }
  }
  assert.ok(warned >= 8, `${warned}`);
});
