// Validation of the network route options (BLE-671). The patterns are matched in native code for
// every request (Kotlin `RoutePatterns`, Swift `ReactNativeRoutes`), never here, and each pattern
// is checked there against `conformance/network/route_patterns.json`. JavaScript guards the TYPES
// and, once, the PATTERN SYNTAX (the same refusal rules as native, so the warning names what native
// refuses), so a privacy control fails closed: a `networkRoutes` that is a string would otherwise be
// ignored and record every raw path, and a refused pattern would otherwise be skipped without a word
// in the developer's console. Pure: no React Native import, so it runs under `node --test`.
export interface NetworkRouteOptions {
  networkRoutes?: unknown;
  networkUnmatchedRoutes?: unknown;
}

function isStringList(value: unknown): value is string[] {
  return Array.isArray(value) && value.every((item) => typeof item === 'string');
}

// The characters a path keeps as typed: unreserved, sub-delimiters, `/`, `:` and `@` (no `%`, `?`,
// `#`, `[`, `]`, space or non-ASCII). Same set as `isPathCharacter` in the native matchers.
const PATH_CHARACTERS = /^[A-Za-z0-9/:@._~!$&'()*+,;=-]+$/;
const PARAMETER_NAME = /^[A-Za-z_][A-Za-z0-9_]*$/;
// The engine's `Limits::kMaxRouteLength`, counted in UTF-16 units as native counts it.
const MAX_ROUTE_LENGTH = 256;

/**
 * True when native refuses the pattern (`RoutePatterns.compile`, `ReactNativeRoutes.compile`): it
 * is not a path of plain segments. Mirrors the native rules one for one; the shared fixture pins
 * that both agree on every case.
 */
export function isRefusedRoutePattern(pattern: string): boolean {
  if (pattern.length === 0 || pattern.length > MAX_ROUTE_LENGTH || pattern[0] !== '/') return true;
  if (!PATH_CHARACTERS.test(pattern)) return true;
  // One leading and one trailing `/` are the path's, not segments.
  const body = pattern.slice(1).replace(/\/$/, '');
  if (body.length === 0) return pattern !== '/';
  for (const part of body.split('/')) {
    if (part === '' || part === '.' || part === '..') return true;
    if (part[0] === ':' && !PARAMETER_NAME.test(part.slice(1))) return true;
  }
  return false;
}

/**
 * The options as native must receive them. Both well-formed (or unset, `null` counts as unset):
 * unchanged. `networkRoutes` present but not an array of strings: it becomes empty. Either option
 * malformed (`networkUnmatchedRoutes` neither `'path'` nor `'drop'`), or a pattern refused: `'drop'`,
 * so a path the application meant to replace by a route is never recorded raw. The warning names
 * every refused pattern and says what is dropped; the caller logs it once.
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
  } else if (isStringList(routes)) {
    const refused = routes.filter(isRefusedRoutePattern);
    if (refused.length > 0) {
      problems.push(
        `refused route pattern${refused.length > 1 ? 's' : ''} ${refused.map((p) => `"${p}"`).join(', ')}`,
      );
      next = { ...next, networkUnmatchedRoutes: 'drop' };
    }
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
      `[Tugboat] ${problems.join('; ')}. A route pattern is a path such as /orders/:id (no query, ` +
      'fragment, percent escape or host). Paths no route pattern matches are dropped, not recorded, ' +
      'until this is fixed.',
  };
}
