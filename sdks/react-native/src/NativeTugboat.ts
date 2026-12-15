import type { TurboModule } from 'react-native';
import { TurboModuleRegistry } from 'react-native';

// Codegen spec. Every method is one call to the same-named `Tugboat` function
// in tugboat-android or the Swift host. Events are built by the shared engine,
// never in JavaScript.
export interface Spec extends TurboModule {
  start(config: Object): void;
  activate(activationRequestId: string): void;
  deactivate(): void;
  stop(): void;
  /**
   * `facts`: a JSON array of engine `navigation` fact inputs to send now. `seeds`: a JSON array
   * of `session_start` facts for the whole navigator tree, kept and replayed at every session
   * start. `focusedRoute`: the route path a tap is rooted at when no screen marker encloses it.
   * `routePaths`: a JSON object, route key -> route path, for the screen markers
   * (`nativeID` `tugboat-route:<key>`): a tap is rooted at the nearest marker above the hit view.
   */
  reportNavigation(facts: string, seeds: string, focusedRoute: string | null, routePaths: string): void;
  // `<Tugboat.Sensitive>` tells native that a mark with this id is rendered (`expectMask`) or gone
  // (`releaseMask`). Native reads the mask rectangles itself; JavaScript never sends one. A mark
  // whose native view was never created masks the React root view (or the whole frame).
  expectMask(id: string): void;
  releaseMask(id: string): void;
  /**
   * The sink counters of the native SDK, `{pending, accepted, dropped}` (numbers), for the whole
   * process. Resolves once, never rejects.
   */
  health(): Promise<Object>;
  /**
   * Expo's `fetch` on iOS only (a JavaScript wrapper, BLE-745): a call began (`url` is scheme, host and
   * path, never a query) and how it ended (`outcome`: `response`, `network_error` or `cancelled`;
   * `statusCode` 0 without a response). `id` pairs the two. A no-op on Android.
   */
  beginFetchCall(id: string, method: string, url: string): void;
  endFetchCall(id: string, outcome: string, statusCode: number): void;
  /**
   * Records an error from its parts (`errorTracking.ts`): `{exceptions: [{type, value?, stack?}],
   * mechanism, handled, fatal, properties?}`. Synchronous: a fatal error is on disk when it returns,
   * before React Native's own handler may end the process. True when native took it.
   */
  captureException(input: Object): boolean;
  setUserId(id: string | null): void;
  setTraits(traits: Object): void;
}

// `get`, not `getEnforcing`: the module does not exist on other platforms.
export default TurboModuleRegistry.get<Spec>('Tugboat');
