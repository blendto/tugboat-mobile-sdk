import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isVerifiedVersion, unverifiedVersionWarning, VERIFIED_MINORS } from './maskVersion.ts';

test('0.88 is verified and says nothing', () => {
  assert.equal(isVerifiedVersion({ major: 0, minor: 88, patch: 1 }), true);
  assert.equal(unverifiedVersionWarning({ major: 0, minor: 88, patch: 0 }), null);
});

test('any other version is not verified and the warning names it and the effect', () => {
  for (const version of [{ major: 0, minor: 89, patch: 0 }, { major: 0, minor: 87 }, { major: 1, minor: 88 }]) {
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

test('the verified list is the one the native hosts use', () => {
  assert.deepEqual([...VERIFIED_MINORS], [88]);
});
