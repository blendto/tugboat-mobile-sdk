import assert from 'node:assert/strict';
import { test } from 'node:test';
import { listItemIndex } from './listItem.ts';

test('a whole number from 0 up is the hint', () => {
  assert.equal(listItemIndex(0), 0);
  assert.equal(listItemIndex(13), 13);
  assert.equal(listItemIndex(2147483647), 2147483647);
});

test('anything else is no hint', () => {
  for (const value of [-1, 1.5, NaN, Infinity, 2147483648, '3', null, undefined, {}]) {
    assert.equal(listItemIndex(value), -1, String(value));
  }
});
