// Loads the native module without letting a throw escape. Importing the package must never throw: under
// react-native-web `TurboModuleRegistry` is undefined and `TurboModuleRegistry.get(...)` throws (BLE-737).
// Keeps the caught error so the "not linked" warning can say why. The caller passes a closure with the literal
// `require('./NativeTugboat')` so Metro still resolves it.
export type NativeLoad<T> = { module: T | null; error: unknown };

export function loadNativeModule<T>(load: () => { default?: T | null } | null | undefined): NativeLoad<T> {
  try {
    return { module: load()?.default ?? null, error: undefined };
  } catch (error) {
    return { module: null, error };
  }
}
