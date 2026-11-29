import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { failClosedNetworkRoutes } from './networkRoutes.ts';

test('unset, null and well-formed options pass through unchanged', () => {
  for (const config of [
    {},
    { networkRoutes: null, networkUnmatchedRoutes: null },
    { networkRoutes: [], networkUnmatchedRoutes: 'path' },
    { networkRoutes: ['/orders/:id'], networkUnmatchedRoutes: 'drop' },
    { networkRoutes: ['/a?b'] }, // pattern syntax is native's to refuse
  ]) {
    const result = failClosedNetworkRoutes(config);
    assert.equal(result.config, config);
    assert.equal(result.warning, null);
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

// The JavaScript guard and the native matchers (RoutePatternsTest.kt, ReactNativeRoutesTests.swift) agree on
// every malformed option in the shared fixture: what JavaScript cleans native would also have dropped.
test('every malformed-option case of the shared fixture is cleaned the way native reads it', () => {
  const fixture = JSON.parse(
    readFileSync(new URL('../../../conformance/network/route_patterns.json', import.meta.url), 'utf8'),
  );
  let malformed = 0;
  for (const item of fixture.cases) {
    const result = failClosedNetworkRoutes({
      networkRoutes: item.networkRoutes,
      networkUnmatchedRoutes: item.networkUnmatchedRoutes,
    });
    const typeProblem = result.warning !== null;
    if (typeProblem) {
      malformed++;
      // Native refuses it too: no route is ever recorded for an unmatched path.
      assert.equal(item.warns, true, item.name);
      assert.equal(result.config.networkUnmatchedRoutes, 'drop', item.name);
    }
  }
  assert.ok(malformed >= 8, `${malformed}`);
});
