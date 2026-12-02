// The React Native minors the Tugboat masks are verified on: the mask lab
// (`internal/docs/lab/rn-masks`) passes on them. Any other version masks the app view whole
// (fail closed), natively. Pure: no React Native import, so it runs under `node --test`.
//
// A minor becomes verified when the mask lab passes on it, on Android and on iOS. Then add it
// here, in `ReactNativeMasks.kt` and in `ReactNativeMasks.swift` (`verifiedMinors`), the
// docs, and the changelog. The three lists should match. Not yet: 0.81 is verified on Android only
// (BLE-774), so it is here and in `ReactNativeMasks.kt` but not in the Swift list, and on iOS this
// warning is silent for 0.81 while the host still masks the app view whole. Remove this note when the
// iOS lab passes on 0.81.
export const VERIFIED_MINORS: readonly number[] = [81, 88];

export interface ReactNativeVersion {
  major?: number;
  minor?: number;
  patch?: number;
}

export function isVerifiedVersion(version: ReactNativeVersion | null | undefined): boolean {
  return version?.major === 0 && typeof version.minor === 'number' && VERIFIED_MINORS.includes(version.minor);
}

/** The one-time warning for a version the masks are not verified on, or null when it is verified. */
export function unverifiedVersionWarning(version: ReactNativeVersion | null | undefined): string | null {
  if (isVerifiedVersion(version)) return null;
  const named = version?.major == null || version.minor == null ? 'unknown' : `${version.major}.${version.minor}`;
  return `[Tugboat] React Native ${named} is not verified for Tugboat masks; the app view is masked whole. Verified: ${VERIFIED_MINORS.map((m) => `0.${m}`).join(', ')}.`;
}
