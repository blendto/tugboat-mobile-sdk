import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isNewArchitecture, LEGACY_ARCHITECTURE_ERROR } from './architecture.ts';

test('Fabric installed is the New Architecture', () => {
  assert.equal(isNewArchitecture({ nativeFabricUIManager: {} }), true);
});

test('bridgeless is the New Architecture', () => {
  assert.equal(isNewArchitecture({ RN$Bridgeless: true }), true);
});

test('neither global is the legacy architecture', () => {
  assert.equal(isNewArchitecture({}), false);
  assert.equal(isNewArchitecture({ nativeFabricUIManager: null, RN$Bridgeless: false }), false);
  assert.equal(isNewArchitecture(undefined), false);
  assert.equal(isNewArchitecture(null), false);
});

test('the error names the fix', () => {
  assert.match(LEGACY_ARCHITECTURE_ERROR, /newArchEnabled=true/);
});
