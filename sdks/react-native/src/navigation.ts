// React Navigation container state -> the session engine's navigation facts
// (stateful-engine.md 8.1). Pure: no React Native import, so it runs under
// `node --test`. Expo Router uses the same container state.

/** One route as the engine reads it (`route` and `routes[]` of a navigation fact). */
export interface FactRoute {
  /** The route `key`: stable for the route's lifetime. */
  instanceId: string;
  /** The path of route names from the root, no params (`Main/Tabs/Home`). */
  name: string;
  type: string;
  overlayKind: 'page' | 'sheet' | 'dialog';
  transitionMs: 0;
}

export interface NavigationFact {
  kind: 'push' | 'pop' | 'replace' | 'remove' | 'session_start';
  navigatorId: string;
  parentNavigatorId?: string;
  /** The key of the route on the parent navigator whose `state` is this navigator (stateful-engine.md 8.3). */
  hostRouteInstanceId?: string;
  route?: FactRoute;
  departing?: { instanceId: string; name: string; type: string };
  skippedInstanceIds?: string[];
  routes?: FactRoute[];
  /** `session_start` only: the host named its first screen after the first frame. */
  captureFrame?: true;
  /** `session_start` only: register the stack with no record (not the end of the visible chain, or a late navigator). */
  silent?: true;
}

/** One navigator of the container state. */
export interface NavigatorModel {
  navigatorId: string;
  parentNavigatorId?: string;
  /** The key of the parent's route that hosts this navigator; absent on the root. */
  hostRouteInstanceId?: string;
  /** Visible routes, bottom to top: a stack's routes, or a tab/drawer navigator's focused route only. */
  routes: FactRoute[];
  /** On the chain of focused routes from the root. */
  visible: boolean;
}

export interface NavigationModel {
  /** Pre-order: a parent before its children. */
  navigators: NavigatorModel[];
  /** The focused leaf route path (`Main/Tabs/Home`), or null before any route exists. */
  focusedPath: string | null;
  /**
   * Route key -> the route's own path (`Tabs`, not its focused leaf `Tabs/Home`), for every route
   * of every navigator. Native roots a tap at the nearest screen marker above the hit view
   * (`routeMarker`), so a control outside the focused leaf (a tab bar, a JS header) keeps the
   * route that encloses it.
   */
  routePaths: Record<string, string>;
}

/** The `nativeID` of the view that marks the screen container of route [key]. */
export const ROUTE_MARKER_PREFIX = 'tugboat-route:';
export function routeMarker(key: string): string {
  return ROUTE_MARKER_PREFIX + key;
}

const ROUTE_TYPE = 'ReactNavigationRoute';
const EXPO_ROOT = '__root';
/** Navigators that show one route at a time: a switch is a `replace` (design note Q13). */
const SINGLE_VISIBLE = new Set(['tab', 'drawer']);

function overlayKindOf(presentation: unknown): FactRoute['overlayKind'] {
  switch (presentation) {
    case 'formSheet':
    case 'pageSheet':
      return 'sheet';
    case 'transparentModal':
    case 'containedTransparentModal':
      return 'dialog';
    default: // card, modal, fullScreenModal, containedModal: a page
      return 'page';
  }
}

/** Expo Router names its root route `__root`: `__root/index` is the plain route `index`. */
function routePath(hostPath: string, name: string): string {
  const path = hostPath === '' ? name : `${hostPath}/${name}`;
  return path.startsWith(`${EXPO_ROOT}/`) ? path.slice(EXPO_ROOT.length + 1) : path;
}

/** The path of the focused leaf under [route]: where a route that hosts a navigator is "at". */
function leafPath(route: any, path: string): string {
  const state = route?.state;
  if (state == null || !Array.isArray(state.routes) || state.routes.length === 0) return path;
  const index = Math.min(Math.max(Number(state.index ?? 0), 0), state.routes.length - 1);
  const child = state.routes[index];
  return leafPath(child, routePath(path, String(child.name)));
}

/**
 * Walks a container state (`navigationRef.getRootState()`). `state.key` is the
 * navigator id and `route.key` the route instance id. Only `routes`, `index`,
 * `key` and `type` are read.
 */
export function modelOf(rootState: any): NavigationModel {
  const navigators: NavigatorModel[] = [];
  let focusedPath: string | null = null;
  const routePaths: Record<string, string> = {};

  const walk = (
    state: any,
    hostPath: string,
    parentId: string | undefined,
    hostKey: string | undefined,
    visible: boolean,
  ): void => {
    if (state == null || !Array.isArray(state.routes) || state.routes.length === 0) return;
    const navigatorId = String(state.key ?? `nav:${hostPath}`);
    const focusedIndex = Math.min(Math.max(Number(state.index ?? 0), 0), state.routes.length - 1);
    const shown: any[] = SINGLE_VISIBLE.has(state.type) ? [state.routes[focusedIndex]] : state.routes;
    const model: NavigatorModel = { navigatorId, routes: [], visible };
    if (parentId !== undefined) model.parentNavigatorId = parentId;
    if (parentId !== undefined && hostKey !== undefined) model.hostRouteInstanceId = hostKey;
    navigators.push(model);
    for (const route of state.routes) {
      if (route?.key != null) routePaths[String(route.key)] = routePath(hostPath, String(route.name));
    }
    for (const route of shown) {
      model.routes.push({
        instanceId: String(route.key ?? route.name),
        // A route that hosts a navigator is named by its focused leaf (`Tabs` is `Tabs/Home` while
        // Home is focused): every fact that reveals it then names the route taps are anchored at.
        // Facts compare route keys only, so a name that moves with focus creates none.
        name: leafPath(route, routePath(hostPath, String(route.name))),
        type: ROUTE_TYPE,
        // Container state carries no screen options, so only an explicit option, if any, is read.
        overlayKind: overlayKindOf(route.options?.presentation),
        transitionMs: 0,
      });
    }
    // Children of every route that has a state, the focused route's last (the visible chain).
    const routes: any[] = state.routes;
    const order = routes.map((_, i) => i).filter((i) => i !== focusedIndex).concat(focusedIndex);
    for (const i of order) {
      const route = routes[i];
      const path = routePath(hostPath, String(route.name));
      const isFocused = i === focusedIndex;
      if (isFocused && visible) focusedPath = path;
      walk(route.state, path, navigatorId, String(route.key ?? route.name), visible && isFocused);
    }
  };

  walk(rootState, '', undefined, undefined, true);
  return { navigators, focusedPath, routePaths };
}

function departingOf(route: FactRoute): NavigationFact['departing'] {
  return { instanceId: route.instanceId, name: route.name, type: route.type };
}

/** The facts that turn stack [from] into stack [to] on one navigator: push, pop, replace, remove. */
function diffStack(nav: NavigatorModel, from: FactRoute[], to: FactRoute[]): NavigationFact[] {
  const base = (kind: NavigationFact['kind']): NavigationFact => {
    const fact: NavigationFact = { kind, navigatorId: nav.navigatorId };
    nestingOf(nav, fact);
    return fact;
  };
  const sameKeys = from.length === to.length && from.every((r, i) => r.instanceId === to[i].instanceId);
  if (sameKeys || to.length === 0) return [];

  const facts: NavigationFact[] = [];
  const top = (list: FactRoute[]) => list[list.length - 1];

  // Non-top routes removed, top unchanged: invisible `remove`s.
  const toKeys = new Set(to.map((r) => r.instanceId));
  const subsequence = to.length < from.length && top(from).instanceId === top(to).instanceId && isSubsequence(from, to);
  if (subsequence) {
    for (const gone of from.filter((r) => !toKeys.has(r.instanceId))) {
      facts.push({ ...base('remove'), route: top(to), departing: departingOf(gone) });
    }
    return facts;
  }

  // A route that survives but sits after a removed one (`[A,B,C]` to `[A,C,D]`) must not be
  // seen as replaced or re-added: remove the routes that went, then diff what is left.
  const fromKeys = new Set(from.map((r) => r.instanceId));
  const goneBelowTop = from.slice(0, -1).filter((r) => !toKeys.has(r.instanceId));
  if (goneBelowTop.length > 0 && to.some((r, i) => fromKeys.has(r.instanceId) && from[i]?.instanceId !== r.instanceId)) {
    const kept = from.filter((r) => toKeys.has(r.instanceId) || r === top(from));
    const removes = goneBelowTop.map((gone) => ({ ...base('remove'), route: top(from), departing: departingOf(gone) }));
    return [...removes, ...diffStack(nav, kept, to)];
  }

  let p = 0;
  while (p < from.length && p < to.length && from[p].instanceId === to[p].instanceId) p++;
  const removed = from.slice(p);
  const added = to.slice(p);
  let current = top(from);

  if (added.length === 0) {
    // Shorter stack: one pop back to the new top; the routes between leave with it.
    const fact: NavigationFact = { ...base('pop'), route: top(to), departing: departingOf(top(from)) };
    const between = removed.slice(0, -1).reverse(); // top first, the departing top excluded
    if (between.length > 0) fact.skippedInstanceIds = between.map((r) => r.instanceId);
    return [fact];
  }

  // Routes between the common prefix and the old top leave invisibly, then the top is replaced.
  for (const gone of removed.slice(0, -1)) {
    facts.push({ ...base('remove'), route: current, departing: departingOf(gone) });
  }
  if (removed.length > 0) {
    facts.push({ ...base('replace'), route: added[0], departing: departingOf(top(from)) });
    current = added[0];
    added.shift();
  }
  for (const route of added) {
    facts.push({ ...base('push'), route, departing: departingOf(current) });
    current = route;
  }
  return facts;
}

function isSubsequence(from: FactRoute[], to: FactRoute[]): boolean {
  let j = 0;
  for (const r of from) if (j < to.length && r.instanceId === to[j].instanceId) j++;
  return j === to.length;
}

/** A nested navigator's parent and host route, on every fact and seed it sends. */
function nestingOf(nav: NavigatorModel, fact: NavigationFact): void {
  if (nav.parentNavigatorId === undefined) return;
  fact.parentNavigatorId = nav.parentNavigatorId;
  if (nav.hostRouteInstanceId !== undefined) fact.hostRouteInstanceId = nav.hostRouteInstanceId;
}

/** The `session_start` seed of one navigator's stack. */
function seedOf(nav: NavigatorModel): NavigationFact {
  const fact: NavigationFact = { kind: 'session_start', navigatorId: nav.navigatorId };
  nestingOf(nav, fact);
  fact.routes = nav.routes;
  return fact;
}

/**
 * `session_start` seeds of every navigator, the visible chain last. Only the last is recorded
 * (the engine takes its top as the visible route): the others are `silent`, so a session start
 * records one `session_start` however many navigators there are. The last seed asks for a frame
 * of its own: the session's first frame was taken before the route was known.
 */
export function seedsOf(model: NavigationModel): NavigationFact[] {
  const ordered = [...model.navigators.filter((n) => !n.visible), ...model.navigators.filter((n) => n.visible)];
  const seeds = ordered.map(seedOf);
  seeds.forEach((seed, i) => {
    if (i === seeds.length - 1) seed.captureFrame = true;
    else seed.silent = true;
  });
  return seeds;
}

/**
 * The facts for a state change, in order. [prev] is null before the first report: the
 * result is then the seeds. A navigator that is new after that (a lazy tab, an auth
 * switch, a brownfield screen) sends a `silent` seed of its stack: its parent's own fact,
 * which names the host route by its focused leaf, already showed the change, so its first
 * screens record nothing (stateful-engine.md 8.1). A navigator that disappeared sends
 * nothing: its host route's own change covers it.
 */
export function diffModels(prev: NavigationModel | null, next: NavigationModel): NavigationFact[] {
  if (prev == null) return seedsOf(next);
  const before = new Map(prev.navigators.map((n) => [n.navigatorId, n]));
  const facts: NavigationFact[] = [];
  for (const nav of next.navigators) {
    // A navigator off the visible chain moves nothing the user sees: its change waits in
    // `reportedAfter` until it joins the chain (after its parent's own fact).
    if (!nav.visible) continue;
    facts.push(...diffStackOrLate(nav, before.get(nav.navigatorId)));
  }
  return facts;
}

/**
 * The model the engine has now been told about: [next], except that a hidden navigator keeps
 * what was last reported for it (nothing, if it was never reported), so that its accumulated
 * change goes out as live facts when it becomes visible.
 */
export function reportedAfter(prev: NavigationModel | null, next: NavigationModel): NavigationModel {
  if (prev == null) return next;
  const before = new Map(prev.navigators.map((n) => [n.navigatorId, n]));
  const navigators: NavigatorModel[] = [];
  for (const nav of next.navigators) {
    if (nav.visible) navigators.push(nav);
    else {
      const old = before.get(nav.navigatorId);
      if (old != null) navigators.push({ ...nav, routes: old.routes });
    }
  }
  return { navigators, focusedPath: next.focusedPath, routePaths: next.routePaths };
}

/** A known navigator's diff, or a late navigator's silent seed (its parent's fact showed it). */
function diffStackOrLate(nav: NavigatorModel, old: NavigatorModel | undefined): NavigationFact[] {
  if (old != null) return diffStack(nav, old.routes, nav.routes);
  return [{ ...seedOf(nav), silent: true }];
}

/**
 * A custom navigator (`Tugboat.setScreen`) as one stack: a new instance id is a push, one
 * already on the stack is a pop back to it, and the same id with a new name renames the
 * route (a replace). Returns the next model.
 */
export function modelAfterSetScreen(prev: NavigationModel | null, name: string, instanceId: string): NavigationModel {
  const navigatorId = 'custom';
  const old = prev?.navigators.find((n) => n.navigatorId === navigatorId)?.routes ?? [];
  const idOf = (r: FactRoute) => r.instanceId.split('@')[0];
  const at = old.findIndex((r) => idOf(r) === instanceId);
  // A reused id with a new name is a new route to the engine (its ids name routes, not screens).
  const renamed = at >= 0 && old[at].name !== name;
  const route: FactRoute = {
    instanceId: renamed ? `${instanceId}@${name}` : instanceId,
    name,
    type: 'CustomRoute',
    overlayKind: 'page',
    transitionMs: 0,
  };
  const routes = at < 0 ? [...old, route] : renamed ? [...old.slice(0, at), route] : old.slice(0, at + 1);
  return { navigators: [{ navigatorId, routes, visible: true }], focusedPath: name, routePaths: {} };
}

/** Where the reporter sends: the facts, the seeds for every session start, the focused route path, the route key -> path map. */
export type NavigationSink = (
  facts: NavigationFact[],
  seeds: NavigationFact[],
  focusedPath: string | null,
  routePaths: Record<string, string>,
) => void;

/**
 * Keeps the two models (React Navigation's container state, and the one custom navigator
 * `setScreen` names) and sends what changed. Native keeps the seeds and replays them at every
 * session start, so the engine has the stack whenever a session begins.
 */
export class NavigationReporter {
  private container: NavigationModel | null = null;
  private custom: NavigationModel | null = null;
  /** What the engine was told (hidden navigators keep their last reported stack). */
  private reported: NavigationModel | null = null;
  /** The latest state of every navigator (its focused route path is what taps anchor to). */
  private current: NavigationModel | null = null;

  private readonly sink: NavigationSink;

  constructor(sink: NavigationSink) {
    this.sink = sink;
  }

  /** The container state changed. A state with no navigator is ignored. */
  containerState(rootState: any): void {
    const model = modelOf(rootState);
    if (model.navigators.length === 0) return;
    this.container = model;
    this.report(model);
  }

  setScreen(name: string, instanceId: string): void {
    this.custom = modelAfterSetScreen(this.custom, name, instanceId);
    this.report(this.custom);
  }

  /**
   * Native `start` ran. A reload makes a new native context that drops what the earlier one was
   * told when `start` runs, even if this context reported first (`NavigationContainer` is ready
   * before a root `useEffect` calls `start`): send the current seeds and route again. The seeds go
   * out as facts too, so the new session's engine has its stack and visible route now; the engine
   * drops a seed for a navigator that already has a stack.
   *
   * The seeds are the model the engine has been told ([reported]), not [current]: a hidden navigator
   * is seeded at the stack last reported for it, the stack its own diff starts from when it becomes
   * visible. Seeding it at its newer stack would make that diff push routes the engine already has
   * (`[X, Y, Y]`), or pop ones it does not. This holds for any session start, including a native one
   * (an activation, a restart) that replays the kept seeds without JavaScript knowing.
   */
  afterStart(): void {
    if (this.reported == null || this.current == null) return;
    const seeds = seedsOf(this.reported);
    this.sink(seeds, seeds, this.current.focusedPath, this.current.routePaths);
  }

  private report(focusedFrom: NavigationModel): void {
    const parts = [this.container, this.custom].filter((m): m is NavigationModel => m != null);
    const next: NavigationModel = {
      navigators: parts.flatMap((m) => m.navigators),
      focusedPath: focusedFrom.focusedPath,
      routePaths: Object.assign({}, ...parts.map((m) => m.routePaths)),
    };
    const facts = diffModels(this.reported, next);
    const reported = reportedAfter(this.reported, next);
    this.reported = reported;
    this.current = next;
    // Seeds are what the engine was told, hidden navigators at their last reported stack (see afterStart).
    this.sink(facts, seedsOf(reported), next.focusedPath, next.routePaths);
  }
}
