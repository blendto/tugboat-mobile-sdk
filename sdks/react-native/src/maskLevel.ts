// The mask level option (BLE-780). A privacy control must fail closed: a value this SDK does not know
// (a typo, a level the other platform has, a wrong type) becomes the default `allTextAndMedia`, never a
// narrower level. Pure: no React Native import, so it runs under `node --test`. The native hosts parse the
// same three names with the same fallback.
export const MASK_LEVELS = ['allTextAndMedia', 'allText', 'sensitiveInputsOnly'] as const;
export type MaskLevel = (typeof MASK_LEVELS)[number];

export const DEFAULT_MASK_LEVEL: MaskLevel = 'allTextAndMedia';

/** The level native must receive: a known name as is (exact, case-sensitive), anything else the default. */
export function parseMaskLevel(value: unknown): MaskLevel {
  return typeof value === 'string' && (MASK_LEVELS as readonly string[]).includes(value)
    ? (value as MaskLevel)
    : DEFAULT_MASK_LEVEL;
}

/** A warning text when `value` is set but not a known level (for the caller to log once), else null. */
export function maskLevelWarning(value: unknown): string | null {
  if (value == null || parseMaskLevel(value) === value) return null;
  return (
    `[Tugboat] maskLevel ${JSON.stringify(value)} is not one of ${MASK_LEVELS.join(', ')}; ` +
    `using '${DEFAULT_MASK_LEVEL}'.`
  );
}
