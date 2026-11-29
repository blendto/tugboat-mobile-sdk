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
   * start. `focusedRoute`: the route path every tap anchor is rooted at.
   */
  reportNavigation(facts: string, seeds: string, focusedRoute: string | null): void;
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

// `get`, not `getEnforcing`: the module does not exist on other platforms.
export default TurboModuleRegistry.get<Spec>('Tugboat');
