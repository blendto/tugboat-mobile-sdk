import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  modelAfterSetScreen,
  modelOf,
  NavigationReporter,
  reportedAfter,
  routeMarker,
} from './navigation.ts';

// BLE-738: a tap is rooted at the nearest screen marker above the hit view; the model carries
// the route key -> route path map the host resolves the marker's key with.

const route = (name: string, key = `${name}-key`, extra: object = {}) => ({ name, key, ...extra });
const stack = (key: string, routes: any[], index = routes.length - 1) => ({ key, type: 'stack', index, routes });
const tabs = (key: string, routes: any[], index = 0) => ({ key, type: 'tab', index, routes });

// Main (stack) > [Tabs (tab) > [Home, Feed], ...extra]
const appState = (tabIndex = 0, extra: any[] = []) =>
  stack('root', [
    route('Tabs', 'tabs-route', { state: tabs('tabs', [route('Home'), route('Feed')], tabIndex) }),
    ...extra,
  ]);

test('routePaths maps every route key to the route own path, not its focused leaf', () => {
  const model = modelOf(appState(1, [route('Detail', 'detail-key')]));
  assert.deepEqual(model.routePaths, {
    'tabs-route': 'Tabs',
    'Home-key': 'Tabs/Home',
    'Feed-key': 'Tabs/Feed',
    'detail-key': 'Detail',
  });
  // The focused leaf path is unchanged: where a tap is rooted when no marker encloses the hit.
  assert.equal(modelOf(appState(0)).focusedPath, 'Tabs/Home');
});

test('routePaths drops the Expo Router root and is empty for a custom navigator', () => {
  const expo = modelOf(stack('r', [route('__root', 'root-key', { state: stack('s', [route('index', 'index-key')]) })]));
  assert.equal(expo.routePaths['index-key'], 'index');
  assert.deepEqual(modelAfterSetScreen(null, 'Cart', 'c1').routePaths, {});
});

test('the reporter sends the merged route map with every report and after start', () => {
  const maps: Record<string, string>[] = [];
  const reporter = new NavigationReporter((_f, _s, _p, routePaths) => maps.push(routePaths));
  reporter.containerState(appState(0));
  reporter.setScreen('Cart', 'c1');
  reporter.afterStart();
  assert.equal(maps.length, 3);
  assert.equal(maps[0]['tabs-route'], 'Tabs');
  assert.equal(maps[2]['tabs-route'], 'Tabs');
});

test('reportedAfter carries the newest route map even for hidden navigators', () => {
  const a = modelOf(appState(0));
  const b = modelOf(appState(1));
  assert.deepEqual(reportedAfter(a, b).routePaths, b.routePaths);
});

test('routeMarker is the nativeID the hosts read', () => {
  assert.equal(routeMarker('Tabs-abc'), 'tugboat-route:Tabs-abc');
});
