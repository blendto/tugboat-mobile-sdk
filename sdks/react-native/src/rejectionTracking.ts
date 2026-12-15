import type { RejectionTrackingOptions } from './errorTracking';

// Platforms other than Android and iOS (react-native-web): no React Native rejection tracker to chain
// to, and nothing is hooked there anyway. Android and iOS take `rejectionTracking.native.ts`.
export function reactNativeRejectionTracking(): RejectionTrackingOptions | null {
  return null;
}
