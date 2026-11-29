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
  setUserId(id: string | null): void;
  setTraits(traits: Object): void;
}

// `get`, not `getEnforcing`: the module does not exist on other platforms. `TurboModuleRegistry` itself
// is undefined under react-native-web, which Expo Router loads a root layout under when it builds its
// server manifest (`web.output: "server"`, the default template): importing this file must not throw there.
export default TurboModuleRegistry?.get<Spec>('Tugboat') ?? null;
