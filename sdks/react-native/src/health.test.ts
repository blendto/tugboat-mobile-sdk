import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readSinkHealth, sinkHealthFrom } from './health.ts';

const noWarn = () => {};

test('the three counts are what native answered', async () => {
  const health = await readSinkHealth({ health: async () => ({ pending: 3, accepted: 9, dropped: 2 }) }, noWarn);
  assert.deepEqual(health, { pending: 3, accepted: 9, dropped: 2 });
});

test('a count survives a reload of the JavaScript context because native keeps it', async () => {
  // Native owns the totals (process-wide); each read just returns them again.
  const native = { health: async () => ({ pending: 0, accepted: 120, dropped: 4 }) };
  assert.deepEqual(await readSinkHealth(native, noWarn), await readSinkHealth(native, noWarn));
});

test('a missing, malformed or negative field is zero', () => {
  assert.deepEqual(sinkHealthFrom(null), { pending: 0, accepted: 0, dropped: 0 });
  assert.deepEqual(sinkHealthFrom('x'), { pending: 0, accepted: 0, dropped: 0 });
  assert.deepEqual(sinkHealthFrom({ pending: -1, accepted: '5', dropped: NaN }), { pending: 0, accepted: 0, dropped: 0 });
  assert.deepEqual(sinkHealthFrom({ accepted: 7.9 }), { pending: 0, accepted: 7, dropped: 0 });
});

test('a rejected native call answers zeros and warns, never rejects', async () => {
  const warnings: unknown[][] = [];
  const health = await readSinkHealth(
    { health: () => Promise.reject(new Error('native failed')) },
    (...args) => warnings.push(args),
  );
  assert.deepEqual(health, { pending: 0, accepted: 0, dropped: 0 });
  assert.equal(warnings.length, 1);
});

test('a native call that throws synchronously answers zeros', async () => {
  const health = await readSinkHealth(
    {
      health: () => {
        throw new Error('sync');
      },
    },
    noWarn,
  );
  assert.deepEqual(health, { pending: 0, accepted: 0, dropped: 0 });
});

test('where the module is not linked the answer is zeros with a warning', async () => {
  const warnings: unknown[][] = [];
  assert.deepEqual(await readSinkHealth(null, (...args) => warnings.push(args)), { pending: 0, accepted: 0, dropped: 0 });
  assert.equal(warnings.length, 1);
});
