import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  diffModels,
  modelAfterSetScreen,
  modelOf,
  NavigationReporter,
  reportedAfter,
  seedsOf,
  type NavigationFact,
} from './navigation.ts';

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
  facts.map(
    (f) =>
      `${f.kind}${f.silent ? ' silent' : ''} ${f.navigatorId} ${(f.route ?? f.routes?.at(-1))?.name ?? ''}${f.departing ? ` <- ${f.departing.name}` : ''}`,
  );

// What the adapter sends over a sequence of states, and the engine's visible route after each
// (the last push / pop / replace names it; a remove's route does not move it).
function replay(states: any[]) {
  const sent: NavigationFact[][] = [];
  const reporter = new NavigationReporter((facts) => sent.push(facts));
  const out: { facts: string[]; engineRoute: string | null; focusedPath: string | null }[] = [];
  let engineRoute: string | null = null;
  for (const state of states) {
    sent.length = 0;
    reporter.containerState(state);
    const facts = sent.flat();
    for (const f of facts) if (f.kind !== 'remove' && f.route) engineRoute = f.route.name;
    out.push({ facts: brief(facts), engineRoute, focusedPath: modelOf(state).focusedPath });
  }
  return out;
}

// Root stack [Tabs (tabs: Home, Profile (stack: ProfileHome, ...)), Detail?]
const exampleState = (o: { tab?: number; detail?: boolean; profile?: any[] }) =>
  stack('root', [
    route('Tabs', 'tabs-route', {
      state: tabs(
        'tabs',
        [route('Home'), route('Profile', 'profile', { state: stack('profile-nav', o.profile ?? [route('ProfileHome')]) })],
        o.tab ?? 0,
      ),
    }),
    ...(o.detail ? [route('Detail')] : []),
  ]);

// Tabs: Home, Feed (stack: feed routes).
const feedState = (o: { tab: number; feed: any[] }) =>
  stack('root', [
    route('Tabs', 'tabs-route', {
      state: tabs('tabs', [route('Home'), route('Feed', 'feed', { state: stack('feed-nav', o.feed) })], o.tab),
    }),
  ]);

test('route names are the path of names, ids are route keys', () => {
  const model = modelOf(appState());
  assert.equal(model.focusedPath, 'Tabs/Home');
  const tabNav = model.navigators.find((n) => n.navigatorId === 'tabs')!;
  assert.equal(tabNav.parentNavigatorId, 'root');
  assert.deepEqual(tabNav.routes.map((r) => [r.instanceId, r.name]), [['Home-key', 'Tabs/Home']]);
});

test('a nested navigator names the key of the route that hosts it; the root names none', () => {
  const model = modelOf(exampleState({ tab: 1 }));
  const host = (id: string) => model.navigators.find((n) => n.navigatorId === id)!.hostRouteInstanceId;
  assert.equal(host('root'), undefined);
  assert.equal(host('tabs'), 'tabs-route');
  assert.equal(host('profile-nav'), 'profile');
  // On every fact and seed of the navigator, with its parent.
  const seeds = seedsOf(model);
  assert.deepEqual(
    seeds.map((s) => [s.navigatorId, s.parentNavigatorId, s.hostRouteInstanceId]),
    [
      ['root', undefined, undefined],
      ['tabs', 'root', 'tabs-route'],
      ['profile-nav', 'tabs', 'profile'],
    ],
  );
  const facts = diff(exampleState({ tab: 1 }), exampleState({ tab: 1, profile: [route('ProfileHome'), route('Edit')] }));
  assert.deepEqual(brief(facts), ['push profile-nav Tabs/Profile/Edit <- Tabs/Profile/ProfileHome']);
  assert.equal(facts[0].hostRouteInstanceId, 'profile');
});

test('seeds: every navigator once, the visible chain last, only the last recorded and asking for a frame', () => {
  const state = stack('root', [
    route('A', 'a', { state: stack('a-nav', [route('A1')]) }),
    route('B', 'b', { state: stack('b-nav', [route('B1'), route('B2')]) }),
  ]);
  const seeds = seedsOf(modelOf(state));
  assert.deepEqual(seeds.map((s) => s.navigatorId), ['a-nav', 'root', 'b-nav']);
  assert.deepEqual(seeds.map((s) => s.captureFrame), [undefined, undefined, true]);
  // One session_start per session: every seed but the visible chain's end registers silently.
  assert.deepEqual(seeds.map((s) => s.silent), [true, true, undefined]);
  assert.equal(seeds[2].routes!.length, 2);
  assert.ok(seeds.every((s) => s.kind === 'session_start' && s.routes!.every((r) => r.transitionMs === 0)));
});

test('first report is the seeds', () => {
  assert.deepEqual(brief(diffModels(null, modelOf(appState()))), ['session_start silent root Tabs/Home', 'session_start tabs Tabs/Home']);
});

test('a single navigator is seeded once, recorded', () => {
  const seeds = seedsOf(modelOf(stack('root', [route('A'), route('B')])));
  assert.deepEqual(brief(seeds), ['session_start root B']);
  assert.equal(seeds[0].silent, undefined);
  assert.equal(seeds[0].captureFrame, true);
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

test('a middle route removed while another is pushed: remove, then push, never a replace of a survivor', () => {
  const from = stack('root', [route('A'), route('B'), route('C')]);
  const to = stack('root', [route('A'), route('C'), route('D')]);
  assert.deepEqual(brief(diff(from, to)), ['remove root C <- B', 'push root D <- C']);
});

test('a middle route removed and the top replaced: remove, then replace the old top', () => {
  const from = stack('root', [route('A'), route('B'), route('C'), route('D')]);
  const to = stack('root', [route('A'), route('C'), route('E')]);
  assert.deepEqual(brief(diff(from, to)), ['remove root D <- B', 'replace root E <- D']);
});

test('several middle routes removed with several pushed', () => {
  const from = stack('root', [route('A'), route('B'), route('C'), route('D')]);
  const to = stack('root', [route('A'), route('D'), route('E'), route('F')]);
  assert.deepEqual(brief(diff(from, to)), [
    'remove root D <- B',
    'remove root D <- C',
    'push root E <- D',
    'push root F <- E',
  ]);
});

test('a reset to a stack that shares only the bottom route keeps it', () => {
  const from = stack('root', [route('A'), route('B'), route('C')]);
  const to = stack('root', [route('A'), route('X')]);
  assert.deepEqual(brief(diff(from, to)), ['remove root C <- B', 'replace root X <- C']);
});

test('the same number of routes with the top swapped is one replace', () => {
  const from = stack('root', [route('A'), route('B')]);
  const to = stack('root', [route('A'), route('C')]);
  assert.deepEqual(brief(diff(from, to)), ['replace root C <- B']);
});

test('the same length with a changed middle and top: remove, replace, nothing else', () => {
  const from = stack('root', [route('A'), route('B'), route('C')]);
  const to = stack('root', [route('A'), route('X'), route('Y')]);
  assert.deepEqual(brief(diff(from, to)), ['remove root C <- B', 'replace root X <- C', 'push root Y <- X']);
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
  assert.equal(facts[0].hostRouteInstanceId, 'tabs-route');
});

test('a navigator that mounts late sends a silent seed of its routes, after its parent', () => {
  const before = stack('root', [route('Login')]);
  const after = stack('root', [
    route('Main', 'main', { state: tabs('tabs', [route('Home')]) }),
  ]);
  // The auth switch replaces Login with Main, whose tab navigator is new: the replace names
  // Main by its focused leaf, so the tabs' first screen records nothing (no Main/Home -> Main/Home push).
  assert.deepEqual(brief(diff(before, after)), [
    'replace root Main/Home <- Login',
    'session_start silent tabs Main/Home',
  ]);
});

test('a late navigator with several routes is one silent seed, bottom to top', () => {
  const before = stack('root', [route('Login')]);
  const after = stack('root', [route('Main', 'main', { state: stack('main-nav', [route('Home'), route('Detail')]) })]);
  const facts = diff(before, after);
  assert.deepEqual(brief(facts), ['replace root Main/Detail <- Login', 'session_start silent main-nav Main/Detail']);
  assert.deepEqual(facts[1].routes!.map((r) => r.instanceId), ['Home-key', 'Detail-key']);
  assert.equal(facts[1].parentNavigatorId, 'root');
  assert.equal(facts[1].captureFrame, undefined);
});

test('a lazy tab navigator appears after the first report', () => {
  const before = stack('root', [route('Tabs', 'tabs-route', { state: tabs('tabs', [route('Home')]) })]);
  const after = stack('root', [
    route('Tabs', 'tabs-route', {
      state: tabs('tabs', [route('Home'), route('Feed', 'feed', { state: stack('feed-nav', [route('Inbox')]) })], 1),
    }),
  ]);
  assert.deepEqual(brief(diff(before, after)), [
    'replace tabs Tabs/Feed/Inbox <- Tabs/Home',
    'session_start silent feed-nav Tabs/Feed/Inbox',
  ]);
});

test('Expo Router: the __root prefix is dropped', () => {
  const state = stack('root', [route('__root', 'r', { state: stack('inner', [route('index'), route('detail/[id]')]) })]);
  const model = modelOf(state);
  assert.equal(model.focusedPath, 'detail/[id]');
  const inner = model.navigators.find((n) => n.navigatorId === 'inner')!;
  assert.deepEqual(inner.routes.map((r) => r.name), ['index', 'detail/[id]']);
});

test('overlay kind: container state has no screen options, so a route is a page; a param is not read', () => {
  const state = stack('root', [
    route('A'),
    route('B', 'b', { params: { presentation: 'formSheet' } }),
    route('C', 'c', { options: { presentation: 'transparentModal' } }),
  ]);
  assert.deepEqual(modelOf(state).navigators[0].routes.map((r) => r.overlayKind), ['page', 'page', 'dialog']);
});

test('empty and malformed states are ignored', () => {
  assert.deepEqual(modelOf(undefined), { navigators: [], focusedPath: null, routePaths: {} });
  assert.deepEqual(modelOf({ routes: [] }), { navigators: [], focusedPath: null, routePaths: {} });
  assert.deepEqual(diffModels(modelOf(appState()), { navigators: [], focusedPath: null, routePaths: {} }), []);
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

test('a route that hosts a navigator is named by its focused leaf', () => {
  const model = modelOf(appState());
  assert.deepEqual(model.navigators.find((n) => n.navigatorId === 'root')!.routes.map((r) => r.name), ['Tabs/Home']);
  assert.equal(model.focusedPath, 'Tabs/Home');
});

test('popping Detail back to a host route: the engine route is the focused leaf, as taps are', () => {
  const steps = replay([exampleState({}), exampleState({ detail: true }), exampleState({})]);
  assert.deepEqual(steps[1].facts, ['push root Detail <- Tabs/Home']);
  assert.deepEqual(steps[2].facts, ['pop root Tabs/Home <- Detail']);
  assert.equal(steps[2].engineRoute, 'Tabs/Home');
});

test("re-visiting a tab: the replace names the tab's focused leaf, the same string every visit", () => {
  const steps = replay([exampleState({ tab: 0 }), exampleState({ tab: 1 }), exampleState({ tab: 0 }), exampleState({ tab: 1 })]);
  assert.deepEqual(steps[1].facts, ['replace tabs Tabs/Profile/ProfileHome <- Tabs/Home']);
  assert.deepEqual(steps[3].facts, ['replace tabs Tabs/Profile/ProfileHome <- Tabs/Home']);
  assert.equal(steps[3].engineRoute, 'Tabs/Profile/ProfileHome');
});

test('the engine route equals the focused path after every step of a sequence', () => {
  const two = [route('ProfileHome'), route('ProfileSettings')];
  const steps = replay([
    exampleState({}),
    exampleState({ tab: 1 }),
    exampleState({ tab: 1, profile: two }),
    exampleState({ tab: 1, profile: two, detail: true }),
    exampleState({ tab: 1, profile: two }),
    exampleState({ tab: 1 }),
    exampleState({ tab: 0 }),
    exampleState({ tab: 0, detail: true }),
    exampleState({ tab: 0 }),
  ]);
  steps.forEach((step, i) => i > 0 && assert.equal(step.engineRoute, step.focusedPath, `step ${i}`));
});

test('removing a route below a host route keeps the engine route on the focused leaf', () => {
  const tabsRoute = () => route('Tabs', 'tabs-route', { state: tabs('tabs', [route('Home')]) });
  const before = stack('root', [route('Login'), tabsRoute()]);
  const after = stack('root', [tabsRoute()]);
  const [fact, ...rest] = diff(before, after);
  assert.equal(rest.length, 0);
  assert.equal(fact.kind, 'remove');
  assert.equal(fact.route!.name, modelOf(after).focusedPath);
});

test("popToTopOnBlur: the blurred tab's pop does not move the visible route", () => {
  const thread = [route('Inbox'), route('Thread')];
  const steps = replay([
    feedState({ tab: 1, feed: thread }),
    feedState({ tab: 0, feed: thread }), // switch to Home; Feed still shows Thread
    feedState({ tab: 0, feed: [route('Inbox')] }), // Feed pops to top after the blur
  ]);
  assert.deepEqual(steps[1].facts, ['replace tabs Tabs/Home <- Tabs/Feed/Thread']);
  assert.deepEqual(steps[2].facts, []);
  assert.equal(steps[2].engineRoute, 'Tabs/Home');
});

test("a hidden navigator's accumulated change goes out when it becomes visible, after its parent", () => {
  const thread = [route('Inbox'), route('Thread')];
  const steps = replay([
    feedState({ tab: 1, feed: thread }),
    feedState({ tab: 0, feed: thread }),
    feedState({ tab: 0, feed: [route('Inbox')] }),
    feedState({ tab: 1, feed: [route('Inbox')] }),
  ]);
  assert.deepEqual(steps[3].facts, [
    'replace tabs Tabs/Feed/Inbox <- Tabs/Home',
    'pop feed-nav Tabs/Feed/Inbox <- Tabs/Feed/Thread',
  ]);
  assert.equal(steps[3].engineRoute, steps[3].focusedPath);
});

test('a preloaded navigator that pushes late while hidden sends nothing until it is visible', () => {
  const steps = replay([
    feedState({ tab: 0, feed: [route('Inbox')] }),
    feedState({ tab: 0, feed: [route('Inbox'), route('Thread')] }), // a preloaded Feed pushes Thread
    feedState({ tab: 1, feed: [route('Inbox'), route('Thread')] }),
  ]);
  assert.deepEqual(steps[1].facts, []);
  assert.deepEqual(steps[2].facts, [
    'replace tabs Tabs/Feed/Thread <- Tabs/Home',
    'push feed-nav Tabs/Feed/Thread <- Tabs/Feed/Inbox',
  ]);
  assert.equal(steps[2].engineRoute, 'Tabs/Feed/Thread');
});

test('a navigator first seen while hidden is seeded silently when it becomes visible', () => {
  const plain = stack('root', [route('Tabs', 'tabs-route', { state: tabs('tabs', [route('Home'), route('Feed')], 0) })]);
  const steps = replay([plain, feedState({ tab: 0, feed: [route('Inbox')] }), feedState({ tab: 1, feed: [route('Inbox')] })]);
  assert.deepEqual(steps[1].facts, []);
  assert.deepEqual(steps[2].facts, ['replace tabs Tabs/Feed/Inbox <- Tabs/Home', 'session_start silent feed-nav Tabs/Feed/Inbox']);
});

test('a remove in a hidden stack sends nothing', () => {
  const steps = replay([
    feedState({ tab: 0, feed: [route('A'), route('B'), route('C')] }),
    feedState({ tab: 0, feed: [route('A'), route('C')] }),
  ]);
  assert.deepEqual(steps[1].facts, []);
});

test("reportedAfter keeps a hidden navigator's last reported stack", () => {
  const a = modelOf(feedState({ tab: 0, feed: [route('Inbox'), route('Thread')] }));
  const b = modelOf(feedState({ tab: 0, feed: [route('Inbox')] }));
  const kept = reportedAfter(a, b).navigators.find((n) => n.navigatorId === 'feed-nav')!;
  assert.deepEqual(kept.routes.map((r) => r.instanceId), ['Inbox-key', 'Thread-key']);
});

// Mimics the native module: `start` of a new context clears what was reported (TugboatModule).
test('a report before Tugboat.start is resent after start, and the engine has the route', () => {
  const native = { facts: [] as NavigationFact[], seeds: [] as NavigationFact[], route: null as string | null };
  const reporter = new NavigationReporter((facts, seeds, route) => {
    native.facts = facts;
    native.seeds = seeds;
    native.route = route;
  });
  reporter.containerState(exampleState({ tab: 1 })); // the new context reports first
  const start = () => {
    native.facts = [];
    native.seeds = [];
    native.route = null;
    reporter.afterStart();
  };
  start();
  assert.equal(native.route, 'Tabs/Profile/ProfileHome');
  assert.ok(native.seeds.length > 0 && native.seeds.at(-1)!.captureFrame === true);
  // The engine gets the same as facts: session_start, stacks and the visible route.
  assert.deepEqual(native.facts, native.seeds);
  start(); // a repeated start sends the same
  assert.equal(native.route, 'Tabs/Profile/ProfileHome');
});

test('afterStart before any report sends nothing', () => {
  let calls = 0;
  new NavigationReporter(() => calls++).afterStart();
  assert.equal(calls, 0);
});

// A minimal engine: per-navigator stacks; a seed is dropped for a navigator that has one (a native
// session start replays the kept seeds, `native.seeds`); a push appends.
function engineStacks(native: { seeds: NavigationFact[] }, live: NavigationFact[][]) {
  const stacks = new Map<string, string[]>();
  const apply = (f: NavigationFact) => {
    const s = stacks.get(f.navigatorId);
    if (f.kind === 'session_start') {
      if (s == null) stacks.set(f.navigatorId, f.routes!.map((r) => r.instanceId));
    } else if (f.kind === 'push') stacks.set(f.navigatorId, [...(s ?? []), f.route!.instanceId]);
    else if (f.kind === 'pop') stacks.set(f.navigatorId, (s ?? []).filter((id) => id !== f.departing!.instanceId));
  };
  return {
    stacks,
    restart: () => {
      stacks.clear();
      native.seeds.forEach(apply); // what native replays at a session start
    },
    facts: () => live.splice(0).flat().forEach(apply),
  };
}

test('hidden stacks do not drift after a restart: JavaScript start or native-only', () => {
  for (const restartWith of ['afterStart', 'native-only'] as const) {
    const native = { seeds: [] as NavigationFact[] };
    const live: NavigationFact[][] = [];
    const reporter = new NavigationReporter((facts, seeds) => {
      native.seeds = seeds;
      live.push(facts);
    });
    const engine = engineStacks(native, live);
    const send = (state: any) => {
      reporter.containerState(state);
      engine.facts();
    };
    send(feedState({ tab: 0, feed: [route('X')] })); // Feed is hidden at [X]
    engine.restart();
    send(feedState({ tab: 0, feed: [route('X'), route('Y')] })); // pushes Y while hidden: nothing is sent
    // A session restart: native replays the kept seeds; a JavaScript start also sends them as facts.
    if (restartWith === 'afterStart') {
      live.length = 0;
      reporter.afterStart();
      engine.stacks.clear();
      engine.restart();
    } else engine.restart();
    send(feedState({ tab: 1, feed: [route('X'), route('Y')] })); // reveal Feed
    assert.deepEqual(engine.stacks.get('feed-nav'), ['X-key', 'Y-key'], restartWith);
  }
});

test('a seed replayed after a restart names a hidden navigator at its last reported stack', () => {
  const native = { seeds: [] as NavigationFact[] };
  const reporter = new NavigationReporter((_facts, seeds) => (native.seeds = seeds));
  reporter.containerState(feedState({ tab: 0, feed: [route('X')] }));
  reporter.containerState(feedState({ tab: 0, feed: [route('X'), route('Y')] }));
  const feed = native.seeds.find((s) => s.navigatorId === 'feed-nav')!;
  assert.deepEqual(feed.routes!.map((r) => r.instanceId), ['X-key']);
  reporter.containerState(feedState({ tab: 1, feed: [route('X'), route('Y')] }));
  assert.deepEqual(native.seeds.find((s) => s.navigatorId === 'feed-nav')!.routes!.map((r) => r.instanceId), ['X-key', 'Y-key']);
});
