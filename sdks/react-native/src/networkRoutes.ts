// Validation of the network route options (BLE-671). The patterns are matched in native code for
// every request (Kotlin `RoutePatterns`, Swift `ReactNativeRoutes`), never here, and each pattern
// is checked there against `conformance/network/route_patterns.json`. JavaScript only guards the
// TYPES, so a privacy control fails closed: a `networkRoutes` that is a string would otherwise be
// ignored and record every raw path. Pure: no React Native import, so it runs under `node --test`.
export interface NetworkRouteOptions {
  networkRoutes?: unknown;
  networkUnmatchedRoutes?: unknown;
}

function isStringList(value: unknown): value is string[] {
  return Array.isArray(value) && value.every((item) => typeof item === 'string');
}

/**
 * The options as native must receive them. Both well-formed (or unset, `null` counts as unset):
 * unchanged. `networkRoutes` present but not an array of strings: it becomes empty. Either option
 * malformed (`networkUnmatchedRoutes` neither `'path'` nor `'drop'`): `'drop'`, so a path the
 * application meant to replace by a route is never recorded raw. Plus a warning text for the
 * caller to log once. Pattern syntax (`?`, `#`, `%`, a host, ...) is refused by native, with its own
 * warning.
 */
export function failClosedNetworkRoutes<T extends NetworkRouteOptions>(
  config: T,
): { config: T; warning: string | null } {
  const problems: string[] = [];
  let next: T = config;
  const routes = config.networkRoutes;
  if (routes != null && !isStringList(routes)) {
    problems.push('networkRoutes must be an array of strings');
    next = { ...next, networkRoutes: [], networkUnmatchedRoutes: 'drop' };
  }
  const unmatched = config.networkUnmatchedRoutes;
  if (unmatched != null && unmatched !== 'path' && unmatched !== 'drop') {
    problems.push("networkUnmatchedRoutes must be 'path' or 'drop'");
    next = { ...next, networkUnmatchedRoutes: 'drop' };
  }
  if (problems.length === 0) return { config, warning: null };
  return {
    config: next,
    warning:
      `[Tugboat] ${problems.join(' and ')}; paths that no route pattern matches are not recorded ` +
      'until it is fixed.',
  };
}
