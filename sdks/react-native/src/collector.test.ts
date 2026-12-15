import assert from 'node:assert/strict';
import { test } from 'node:test';
import { collectorProblem } from './collector.ts';

test('a given baseUrl is accepted', () => {
  assert.equal(collectorProblem({ collector: { apiKey: 'k', baseUrl: 'http://127.0.0.1:3000' } }), null);
  assert.equal(collectorProblem({ collector: { apiKey: 'k', baseUrl: 'https://collector.example.com' } }), null);
});

test('a missing, null, blank or non-string baseUrl is refused: there is no default collector', () => {
  for (const baseUrl of [undefined, null, '', '   ', 42]) {
    const problem = collectorProblem({ collector: { apiKey: 'k', baseUrl } });
    assert.match(problem ?? '', /collector\.baseUrl` is required/, String(baseUrl));
  }
  assert.match(collectorProblem({ collector: { apiKey: 'k' } }) ?? '', /collector\.baseUrl` is required/);
});

test('a config without a collector is refused', () => {
  for (const config of [{}, null, undefined, { collector: 'x' }]) {
    assert.match(collectorProblem(config) ?? '', /`collector` \(\{ baseUrl, apiKey \}\) is required/);
  }
});
