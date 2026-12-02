import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isVerifiedVersion, unverifiedVersionWarning, VERIFIED_MINORS } from './maskVersion.ts';

test('0.81 and 0.88 are verified and say nothing', () => {
  assert.equal(isVerifiedVersion({ major: 0, minor: 88, patch: 1 }), true);
  assert.equal(unverifiedVersionWarning({ major: 0, minor: 88, patch: 0 }), null);
  assert.equal(isVerifiedVersion({ major: 0, minor: 81, patch: 6 }), true);
  assert.equal(unverifiedVersionWarning({ major: 0, minor: 81, patch: 5 }), null);
});

test('any other version is not verified and the warning names it and the effect', () => {
  for (const version of [{ major: 0, minor: 89, patch: 0 }, { major: 0, minor: 82 }, { major: 1, minor: 88 }]) {
    assert.equal(isVerifiedVersion(version), false);
    const text = unverifiedVersionWarning(version)!;
    assert.ok(text.includes(`React Native ${version.major}.${version.minor}`), text);
    assert.ok(text.includes('the app view is masked whole'), text);
    assert.ok(text.includes('0.88'), text);
  }
});

test('an unknown version is not verified', () => {
  assert.equal(isVerifiedVersion(undefined), false);
  assert.ok(unverifiedVersionWarning(null)!.includes('React Native unknown'));
});

test('the verified list is the one the Android host uses', () => {
  // The iOS host's list (`ReactNativeMasks.swift`) still has 88 only: 0.81 waits for the iOS lab (BLE-774).
  assert.deepEqual([...VERIFIED_MINORS], [81, 88]);
});
