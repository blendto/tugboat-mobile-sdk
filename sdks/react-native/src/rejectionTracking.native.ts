import type { RejectionTrackingOptions } from './errorTracking';

// The promise rejection tracker React Native installs on Hermes in a development build (its
// "Uncaught (in promise)" warning, `Libraries/Core/polyfillPromise.js`). Hermes keeps one tracker and
// cannot return it, so Tugboat's tracker calls this one. A release build installs none. A `.native`
// file: react-native-web has no such module, and the web bundle takes `rejectionTracking.ts`.
export function reactNativeRejectionTracking(): RejectionTrackingOptions | null {
  if (typeof __DEV__ === 'undefined' || !__DEV__) return null;
  try {
    return require('react-native/Libraries/promiseRejectionTrackingOptions').default ?? null;
  } catch {
    return null;
  }
}
