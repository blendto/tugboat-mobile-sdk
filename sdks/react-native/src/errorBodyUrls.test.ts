import assert from 'node:assert/strict';
import { test } from 'node:test';
import { failClosedErrorBodyUrls } from './errorBodyUrls.ts';

test('unset, null and well-formed options pass through unchanged', () => {
  for (const config of [
    {},
    { networkErrorBodyDenyUrls: null, networkErrorBodyUrls: null },
    { networkErrorBodyDenyUrls: [], networkErrorBodyUrls: [] },
    { networkErrorBodyDenyUrls: ['api.example.com/auth/*'], networkErrorBodyUrls: ['api.example.com'] },
  ]) {
    const result = failClosedErrorBodyUrls(config);
    assert.equal(result.config, config);
    assert.equal(result.warning, null);
  }
});

test('a deny list that is not an array keeps no error body at all', () => {
  const result = failClosedErrorBodyUrls({ networkErrorBodyDenyUrls: 'api.example.com/auth/*', other: 1 });
  assert.deepEqual(result.config.networkErrorBodyUrls, []);
  assert.deepEqual(result.config.networkErrorBodyDenyUrls, []);
  assert.equal(result.config.other, 1);
  assert.ok(result.warning!.includes('networkErrorBodyDenyUrls'), result.warning!);
});

test('a non-string entry in either list keeps no error body at all', () => {
  for (const config of [
    { networkErrorBodyDenyUrls: ['ok.example.com', 7] },
    { networkErrorBodyDenyUrls: [null] },
    { networkErrorBodyUrls: ['ok.example.com', {}] },
    { networkErrorBodyUrls: 'ok.example.com', networkErrorBodyDenyUrls: ['x.example.com'] },
  ]) {
    const result = failClosedErrorBodyUrls(config);
    assert.deepEqual(result.config.networkErrorBodyUrls, []);
    assert.deepEqual(result.config.networkErrorBodyDenyUrls, []);
    assert.ok(result.warning!.includes('array of strings'), result.warning!);
  }
});

test('the warning names every malformed option', () => {
  const result = failClosedErrorBodyUrls({ networkErrorBodyDenyUrls: 1, networkErrorBodyUrls: 2 });
  assert.ok(result.warning!.includes('networkErrorBodyDenyUrls and networkErrorBodyUrls'));
});
