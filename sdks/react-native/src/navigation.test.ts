import assert from 'node:assert/strict';
import { test } from 'node:test';
import { diffModels, modelAfterSetScreen, modelOf, seedsOf } from './navigation.ts';

const route = (name: string, key = `${name}-key`, extra: object = {}) => ({ name, key, ...extra });
const stack = (key: string, routes: any[], index = routes.length - 1) => ({ key, type: 'stack', index, routes });
const tabs = (key: string, routes: any[], index = 0) => ({ key, type: 'tab', index, routes });

// Main (stack) > [Tabs (tab) > [Home, Feed], Detail]
const appState = (tabIndex = 0, extra: any[] = []) =>
  stack('root', [
    route('Tabs', 'tabs-route', {
      state: tabs('tabs', [route('Home'), route('Feed', 'Feed-key')], tabIndex),
    }),
    ...extra,
  ]);

const diff = (a: any, b: any) => diffModels(a == null ? null : modelOf(a), modelOf(b));
const brief = (facts: any[]) =>
  facts.map((f) => `${f.kind} ${f.navigatorId} ${f.route?.name ?? ''}${f.departing ? ` <- ${f.departing.name}` : ''}`);

test('route names are the path of names, ids are route keys', () => {
  const model = modelOf(appState());
  assert.equal(model.focusedPath, 'Tabs/Home');
  const tabNav = model.navigators.find((n) => n.navigatorId === 'tabs')!;
  assert.equal(tabNav.parentNavigatorId, 'root');
  assert.deepEqual(tabNav.routes.map((r) => [r.instanceId, r.name]), [['Home-key', 'Tabs/Home']]);
});

test('seeds: every navigator once, the visible chain last, the last asks for a frame', () => {
  const state = stack('root', [
    route('A', 'a', { state: stack('a-nav', [route('A1')]) }),
    route('B', 'b', { state: stack('b-nav', [route('B1'), route('B2')]) }),
  ]);
  const seeds = seedsOf(modelOf(state));
  assert.deepEqual(seeds.map((s) => s.navigatorId), ['a-nav', 'root', 'b-nav']);
  assert.deepEqual(seeds.map((s) => s.captureFrame), [undefined, undefined, true]);
  assert.equal(seeds[2].routes!.length, 2);
  assert.ok(seeds.every((s) => s.kind === 'session_start' && s.routes!.every((r) => r.transitionMs === 0)));
});

test('first report is the seeds', () => {
  assert.deepEqual(diffModels(null, modelOf(appState())).map((f) => f.kind), ['session_start', 'session_start']);
});

test('push, pop and replace on a stack', () => {
  const s0 = stack('root', [route('A')]);
  const s1 = stack('root', [route('A'), route('B')]);
  const s2 = stack('root', [route('A'), route('C')]);
  assert.deepEqual(brief(diff(s0, s1)), ['push root B <- A']);
  assert.deepEqual(brief(diff(s1, s0)), ['pop root A <- B']);
  assert.deepEqual(brief(diff(s1, s2)), ['replace root C <- B']);
  assert.deepEqual(diff(s1, s1), []);
});

test('popping several routes is one pop with the skipped routes, top first', () => {
  const from = stack('root', [route('A'), route('B'), route('C'), route('D')]);
  const to = stack('root', [route('A')]);
  const [fact, ...rest] = diff(from, to);
  assert.equal(rest.length, 0);
  assert.equal(fact.kind, 'pop');
  assert.equal(fact.departing!.instanceId, 'D-key');
  assert.deepEqual(fact.skippedInstanceIds, ['C-key', 'B-key']);
  assert.equal(fact.route!.instanceId, 'A-key');
});

test('removing a route below the top is an invisible remove', () => {
  const from = stack('root', [route('A'), route('B'), route('C')]);
  const to = stack('root', [route('A'), route('C')]);
  assert.deepEqual(brief(diff(from, to)), ['remove root C <- B']);
});

test('a reset goes out as the equivalent facts, in order', () => {
  const from = stack('root', [route('A'), route('B'), route('C')]);
  const to = stack('root', [route('X'), route('Y')]);
  assert.deepEqual(brief(diff(from, to)), [
    'remove root C <- A',
    'remove root C <- B',
    'replace root X <- C',
    'push root Y <- X',
  ]);
});

test('a tab switch is a replace on the tab navigator, departing the old tab', () => {
  const facts = diff(appState(0), appState(1));
  assert.deepEqual(brief(facts), ['replace tabs Tabs/Feed <- Tabs/Home']);
  assert.equal(facts[0].parentNavigatorId, 'root');
});

test('a navigator that mounts late sends push for its routes, parents first', () => {
  const before = stack('root', [route('Login')]);
  const after = stack('root', [
    route('Main', 'main', { state: tabs('tabs', [route('Home')]) }),
  ]);
  // The auth switch replaces Login with Main, whose tab navigator is new.
  assert.deepEqual(brief(diff(before, after)), [
    'replace root Main <- Login',
    'push tabs Main/Home',
  ]);
});

test('a lazy tab navigator appears after the first report', () => {
  const before = stack('root', [route('Tabs', 'tabs-route', { state: tabs('tabs', [route('Home')]) })]);
  const after = stack('root', [
    route('Tabs', 'tabs-route', {
      state: tabs('tabs', [route('Home'), route('Feed', 'feed', { state: stack('feed-nav', [route('Inbox')]) })], 1),
    }),
  ]);
  assert.deepEqual(brief(diff(before, after)), [
    'replace tabs Tabs/Feed <- Tabs/Home',
    'push feed-nav Tabs/Feed/Inbox',
  ]);
});

test('Expo Router: the __root prefix is dropped', () => {
  const state = stack('root', [route('__root', 'r', { state: stack('inner', [route('index'), route('detail/[id]')]) })]);
  const model = modelOf(state);
  assert.equal(model.focusedPath, 'detail/[id]');
  const inner = model.navigators.find((n) => n.navigatorId === 'inner')!;
  assert.deepEqual(inner.routes.map((r) => r.name), ['index', 'detail/[id]']);
});

test('overlay kind follows the presentation', () => {
  const state = stack('root', [
    route('A'),
    route('B', 'b', { params: { presentation: 'formSheet' } }),
    route('C', 'c', { params: { presentation: 'transparentModal' } }),
  ]);
  assert.deepEqual(modelOf(state).navigators[0].routes.map((r) => r.overlayKind), ['page', 'sheet', 'dialog']);
});

test('empty and malformed states are ignored', () => {
  assert.deepEqual(modelOf(undefined), { navigators: [], focusedPath: null });
  assert.deepEqual(modelOf({ routes: [] }), { navigators: [], focusedPath: null });
  assert.deepEqual(diffModels(modelOf(appState()), { navigators: [], focusedPath: null }), []);
});

test('setScreen: a new id pushes, a seen id pops, a renamed id replaces', () => {
  let model = modelAfterSetScreen(null, 'Home', 'home');
  const step = (name: string, id: string) => {
    const next = modelAfterSetScreen(model, name, id);
    const facts = diffModels(model, next);
    model = next;
    return brief(facts);
  };
  assert.deepEqual(step('Detail', 'detail'), ['push custom Detail <- Home']);
  assert.deepEqual(step('Home', 'home'), ['pop custom Home <- Detail']);
  assert.deepEqual(step('Start', 'home'), ['replace custom Start <- Home']);
});
