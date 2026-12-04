'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { assertNewArchitecture, assertGradlePropertiesNewArchitecture } = require('./withTugboat');

test('accepts a config that does not mention the architecture', () => {
  assertNewArchitecture({});
  assertNewArchitecture({ android: {}, newArchEnabled: true });
});

test('rejects newArchEnabled: false at any level', () => {
  assert.throws(() => assertNewArchitecture({ newArchEnabled: false }), /New Architecture/);
  assert.throws(() => assertNewArchitecture({ android: { newArchEnabled: false } }), /New Architecture/);
  assert.throws(() => assertNewArchitecture({ ios: { newArchEnabled: false } }), /New Architecture/);
});

test('gradle properties: only newArchEnabled=false fails', () => {
  assertGradlePropertiesNewArchitecture([{ type: 'property', key: 'newArchEnabled', value: 'true' }]);
  assertGradlePropertiesNewArchitecture([{ type: 'comment', value: 'x' }]);
  assert.throws(
    () => assertGradlePropertiesNewArchitecture([{ type: 'property', key: 'newArchEnabled', value: 'false' }]),
    /New Architecture/,
  );
});

test('accepts an Expo SDK 54 config (the lowest supported SDK)', () => {
  assert.doesNotThrow(() =>
    assertNewArchitecture({ sdkVersion: '54.0.0', newArchEnabled: true, android: {}, ios: {} }),
  );
  assert.doesNotThrow(() =>
    assertGradlePropertiesNewArchitecture([{ type: 'property', key: 'newArchEnabled', value: 'true' }]),
  );
});
