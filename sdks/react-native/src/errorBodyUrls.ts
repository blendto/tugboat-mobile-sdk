// Validation of the error-body URL options (BLE-623). A privacy control must fail closed: a deny
// list that is a string, or has a non-string entry, would otherwise be ignored and keep every error
// body. Pure: no React Native import, so it runs under `node --test`.
export interface ErrorBodyUrlOptions {
  networkErrorBodyDenyUrls?: unknown;
  networkErrorBodyUrls?: unknown;
}

function isStringList(value: unknown): value is string[] {
  return Array.isArray(value) && value.every((item) => typeof item === 'string');
}

/**
 * The options as native must receive them. Both well-formed (or unset, `null` counts as unset):
 * unchanged. Either present but not an array of strings: the allow list becomes empty, which keeps
 * no error body at all (and the deny list is cleared so native sees one clean shape), plus a
 * warning text for the caller to log once.
 */
export function failClosedErrorBodyUrls<T extends ErrorBodyUrlOptions>(
  config: T,
): { config: T; warning: string | null } {
  const bad: string[] = [];
  for (const key of ['networkErrorBodyDenyUrls', 'networkErrorBodyUrls'] as const) {
    const value = config[key];
    if (value != null && !isStringList(value)) bad.push(key);
  }
  if (bad.length === 0) return { config, warning: null };
  return {
    config: { ...config, networkErrorBodyDenyUrls: [], networkErrorBodyUrls: [] },
    warning:
      `[Tugboat] ${bad.join(' and ')} must be an array of strings; no error response body will ` +
      'be kept until it is fixed.',
  };
}
