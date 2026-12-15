/**
 * Why `Tugboat.start` cannot use `config.collector`, or null when it can. The app always passes
 * `collector.baseUrl`: the SDK has no built-in collector address. Only a missing or blank URL is
 * refused here; native checks that the URL is absolute `http` or `https` with a host.
 */
export function collectorProblem(config: unknown): string | null {
  const collector = (config as { collector?: unknown } | null | undefined)?.collector;
  if (collector == null || typeof collector !== 'object') {
    return 'Tugboat.start: `collector` ({ baseUrl, apiKey }) is required; Tugboat did not start.';
  }
  const baseUrl = (collector as { baseUrl?: unknown }).baseUrl;
  if (typeof baseUrl !== 'string' || baseUrl.trim() === '') {
    return 'Tugboat.start: `collector.baseUrl` is required (the SDK has no default collector); Tugboat did not start.';
  }
  return null;
}
