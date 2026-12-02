import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isNewArchitecture, LEGACY_ARCHITECTURE_ERROR, viewMode } from './architecture.ts';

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

test('the views: native on the New Architecture, a plain View on legacy, a fragment off Android and iOS', () => {
  assert.equal(viewMode(true, false), 'native');
  assert.equal(viewMode(true, true), 'view');
  assert.equal(viewMode(false, false), 'fragment');
  assert.equal(viewMode(false, true), 'fragment');
});

test('the error says the views stay plain Views', () => {
  assert.match(LEGACY_ARCHITECTURE_ERROR, /plain View/);
});
