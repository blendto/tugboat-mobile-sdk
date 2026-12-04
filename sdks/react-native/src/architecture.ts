// The package supports the New Architecture only (Fabric views, TurboModules). On the legacy
// architecture the native views cannot be created (`Could not find generated setter for class
// ...TugboatSensitiveViewManager`), so capture is not started and the views render as plain ones
// (BLE-775). Pure: reads the globals it is given, no React Native import, so it runs under
// `node --test`.
//
// React Native sets `nativeFabricUIManager` when Fabric is installed, and `RN$Bridgeless` in
// bridgeless mode, both before the app's JavaScript runs. Neither exists on the legacy architecture.
export function isNewArchitecture(globals: object | null | undefined): boolean {
  const g = (globals ?? {}) as { nativeFabricUIManager?: unknown; RN$Bridgeless?: unknown };
  return g.nativeFabricUIManager != null || g.RN$Bridgeless === true;
}

export const LEGACY_ARCHITECTURE_ERROR =
  '[Tugboat] This app runs the React Native legacy architecture, which @tugboat-ai/react-native does not support: ' +
  'capture is not started (nothing is recorded) and <Tugboat.Sensitive> and <Tugboat.ListItem> render a plain View with their props. ' +
  'Enable the New Architecture (`newArchEnabled=true` in android/gradle.properties; `RCT_NEW_ARCH_ENABLED=1 pod install` on iOS).';

/**
 * What `Tugboat.Sensitive` and `Tugboat.ListItem` render: `native` (the native view), `view` (a plain
 * `View` that keeps the props, on the legacy architecture) or `fragment` (children only, on a platform
 * that is neither Android nor iOS).
 */
export type ViewMode = 'native' | 'view' | 'fragment';

export function viewMode(platformSupported: boolean, legacyArchitecture: boolean): ViewMode {
  if (!platformSupported) return 'fragment';
  return legacyArchitecture ? 'view' : 'native';
}
