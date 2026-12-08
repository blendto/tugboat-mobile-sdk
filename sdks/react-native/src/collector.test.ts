import assert from 'node:assert/strict';
import { test } from 'node:test';
import { DEFAULT_COLLECTOR_BASE_URL, withDefaultCollector } from './collector.ts';

test('a missing or null baseUrl is Tugboat\'s collector', () => {
  assert.equal(DEFAULT_COLLECTOR_BASE_URL, 'https://collector.gettugboat.com');
  const missing = withDefaultCollector({ collector: { apiKey: 'k' }, app: { name: 'a' } });
  assert.deepEqual(missing, {
    collector: { apiKey: 'k', baseUrl: 'https://collector.gettugboat.com' },
    app: { name: 'a' },
  });
  const nulled = withDefaultCollector({ collector: { apiKey: 'k', baseUrl: null } });
  assert.equal(nulled.collector.baseUrl, 'https://collector.gettugboat.com');
});

test('a given baseUrl is kept, an empty one too (native refuses it)', () => {
  const own = { collector: { apiKey: 'k', baseUrl: 'http://127.0.0.1:3000' } };
  assert.equal(withDefaultCollector(own), own);
  assert.equal(withDefaultCollector({ collector: { apiKey: 'k', baseUrl: '' } }).collector.baseUrl, '');
});

test('a config without a collector is passed on unchanged', () => {
  const config = {} as { collector: { apiKey: string } };
  assert.equal(withDefaultCollector(config), config);
});
