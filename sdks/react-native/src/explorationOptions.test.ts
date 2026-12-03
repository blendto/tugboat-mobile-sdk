import assert from 'node:assert/strict';
import { test } from 'node:test';
import { explorationOptions } from './explorationOptions.ts';

test('everything is off by default', () => {
  assert.deepEqual(explorationOptions({}), { emitSceneInventory: false, deviceFarmOverrides: false });
});

test('a boolean true turns a flag on and the run id is trimmed', () => {
  assert.deepEqual(
    explorationOptions({ emitSceneInventory: true, deviceFarmOverrides: true, explorationRunId: ' run-1 ' }),
    { emitSceneInventory: true, deviceFarmOverrides: true, explorationRunId: 'run-1' },
  );
});

test('a wrong type is the default, never on', () => {
  for (const wrong of ['true', 'yes', 1, {}, [], null, undefined, false]) {
    const o = explorationOptions({ emitSceneInventory: wrong, deviceFarmOverrides: wrong });
    assert.equal(o.emitSceneInventory, false, String(wrong));
    assert.equal(o.deviceFarmOverrides, false, String(wrong));
  }
});

test('a blank or non-string run id is omitted', () => {
  for (const wrong of ['', '   ', 5, true, null, {}, ['x']]) {
    assert.equal('explorationRunId' in explorationOptions({ explorationRunId: wrong }), false, String(wrong));
  }
});
