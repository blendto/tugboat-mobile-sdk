import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  DEFAULT_CAPTURE_PIXEL_RATIO,
  MAX_CAPTURE_PIXEL_RATIO,
  parseCaptureSizing,
  withoutCaptureSizing,
} from './captureSizing.ts';

test('unset and null send nothing, with no warning', () => {
  assert.deepEqual(parseCaptureSizing({}), { options: {}, warning: null });
  assert.deepEqual(parseCaptureSizing(undefined), { options: {}, warning: null });
  assert.deepEqual(
    parseCaptureSizing({ capturePixelRatio: null, captureMaxWidth: null, captureMaxHeight: null, degradedCaptureScale: null }),
    { options: {}, warning: null },
  );
  assert.equal(DEFAULT_CAPTURE_PIXEL_RATIO, 0.75);
});

test('valid values are sent as is', () => {
  assert.deepEqual(
    parseCaptureSizing({ capturePixelRatio: 1.5, captureMaxWidth: 720, captureMaxHeight: 1600, degradedCaptureScale: 1 }),
    { options: { capturePixelRatio: 1.5, captureMaxWidth: 720, captureMaxHeight: 1600, degradedCaptureScale: 1 }, warning: null },
  );
  assert.deepEqual(parseCaptureSizing({ capturePixelRatio: 4 }).options, { capturePixelRatio: 4 });
  assert.deepEqual(parseCaptureSizing({ captureMaxWidth: 720.9 }).options, { captureMaxWidth: 720 });
});

test('a ratio that is not a positive number is left out, with one warning', () => {
  for (const bad of [0, -1, Number.NaN, Number.POSITIVE_INFINITY, '1.5', true, {}]) {
    const { options, warning } = parseCaptureSizing({ capturePixelRatio: bad });
    assert.deepEqual(options, {}, String(bad));
    assert.match(warning ?? '', /capturePixelRatio .* using 0\.75/);
  }
});

test('the warning prints numbers as numbers (NaN, Infinity) and other values as JSON', () => {
  assert.match(parseCaptureSizing({ capturePixelRatio: Number.NaN }).warning ?? '', /capturePixelRatio NaN is not/);
  assert.match(
    parseCaptureSizing({ captureMaxHeight: Number.POSITIVE_INFINITY }).warning ?? '',
    /captureMaxHeight Infinity is not/,
  );
  assert.match(
    parseCaptureSizing({ degradedCaptureScale: Number.NEGATIVE_INFINITY }).warning ?? '',
    /degradedCaptureScale -Infinity is not/,
  );
  assert.match(parseCaptureSizing({ captureMaxWidth: -2 }).warning ?? '', /captureMaxWidth -2 is not/);
  assert.match(parseCaptureSizing({ capturePixelRatio: '1.5' }).warning ?? '', /capturePixelRatio "1\.5" is not/);
  assert.match(parseCaptureSizing({ capturePixelRatio: { a: 1 } }).warning ?? '', /capturePixelRatio \{"a":1\} is not/);
  assert.doesNotMatch(parseCaptureSizing({ capturePixelRatio: Number.NaN }).warning ?? '', /null/);
});

test('a ratio above the bound is the bound', () => {
  const { options, warning } = parseCaptureSizing({ capturePixelRatio: 10 });
  assert.deepEqual(options, { capturePixelRatio: MAX_CAPTURE_PIXEL_RATIO });
  assert.match(warning ?? '', /above 4; using 4/);
});

test('bad limits and scales are left out, all in one warning', () => {
  const { options, warning } = parseCaptureSizing({
    captureMaxWidth: 0,
    captureMaxHeight: '800',
    degradedCaptureScale: 1.5,
  });
  assert.deepEqual(options, {});
  assert.match(warning ?? '', /captureMaxWidth 0 .*captureMaxHeight "800" .*degradedCaptureScale 1\.5/);
  for (const bad of [0, -0.1, Number.NaN, 2]) {
    assert.deepEqual(parseCaptureSizing({ degradedCaptureScale: bad }).options, {});
  }
});

test('the raw options are removed before the checked ones are added', () => {
  const config = { enabled: true, capturePixelRatio: 'x', captureMaxWidth: 5, degradedCaptureScale: 0.5 };
  assert.deepEqual(withoutCaptureSizing(config), { enabled: true });
  assert.equal(config.capturePixelRatio, 'x', 'the caller’s object is not changed');
});
