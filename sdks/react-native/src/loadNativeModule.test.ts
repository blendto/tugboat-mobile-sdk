import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadNativeModule } from './loadNativeModule.ts';

test('a load that throws gives no module and keeps the error', () => {
  const boom = new Error('TurboModuleRegistry is undefined');
  const r = loadNativeModule(() => {
    throw boom;
  });
  assert.equal(r.module, null);
  assert.equal(r.error, boom);
});

test('a missing default export gives no module', () => {
  assert.equal(loadNativeModule(() => ({})).module, null);
  assert.equal(loadNativeModule(() => ({ default: null })).module, null);
  assert.equal(loadNativeModule(() => undefined).module, null);
});

test('a present module is returned', () => {
  const native = { start: () => {} };
  const r = loadNativeModule(() => ({ default: native }));
  assert.equal(r.module, native);
  assert.equal(r.error, undefined);
});
