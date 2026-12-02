import assert from 'node:assert/strict';
import { test } from 'node:test';
import { DEFAULT_MASK_LEVEL, MASK_LEVELS, maskLevelWarning, parseMaskLevel } from './maskLevel.ts';

test('the three levels parse to themselves', () => {
  for (const level of ['allTextAndMedia', 'allText', 'sensitiveInputsOnly']) {
    assert.equal(parseMaskLevel(level), level);
    assert.equal(maskLevelWarning(level), null);
  }
  assert.deepEqual([...MASK_LEVELS], ['allTextAndMedia', 'allText', 'sensitiveInputsOnly']);
});

test('unset and null stay the default, with no warning', () => {
  assert.equal(DEFAULT_MASK_LEVEL, 'allTextAndMedia');
  assert.equal(parseMaskLevel(undefined), 'allTextAndMedia');
  assert.equal(parseMaskLevel(null), 'allTextAndMedia');
  assert.equal(maskLevelWarning(undefined), null);
  assert.equal(maskLevelWarning(null), null);
});

test('an unknown value falls back to allTextAndMedia, never to a narrower level', () => {
  const unknown = [
    'explicitOnly', // a Flutter level, not offered here
    'allTextExceptActionable',
    'nonAssetImagesOnly',
    'ALLTEXT',
    'alltext',
    ' allText',
    'allText ',
    'sensitiveinputsonly',
    '',
    'none',
    0,
    1,
    true,
    false,
    {},
    [],
    ['allText'],
    { toString: () => 'allText' },
  ];
  for (const value of unknown) {
    assert.equal(parseMaskLevel(value), 'allTextAndMedia', JSON.stringify(value));
  }
});

test('an unknown value gets a warning that names the allowed levels', () => {
  const text = maskLevelWarning('explicitOnly')!;
  assert.ok(text.includes('"explicitOnly"'), text);
  assert.ok(text.includes('allText'), text);
  assert.ok(text.includes("using 'allTextAndMedia'"), text);
  assert.ok(maskLevelWarning(3) != null);
});
