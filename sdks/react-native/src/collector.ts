/** Tugboat's collector: `collector.baseUrl` when it is left out. */
export const DEFAULT_COLLECTOR_BASE_URL = 'https://collector.gettugboat.com';

/**
 * The collector `Tugboat.start` sends to native: `baseUrl` is Tugboat's collector when it is missing or
 * null. Any other value, an empty string included, is passed on and native checks it.
 */
export function withDefaultCollector<T extends { collector: { baseUrl?: string | null; apiKey: string } }>(
  config: T,
): T {
  const collector = config?.collector;
  if (collector == null || collector.baseUrl != null) return config;
  return { ...config, collector: { ...collector, baseUrl: DEFAULT_COLLECTOR_BASE_URL } };
}
