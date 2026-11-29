/**
 * The row index to send native: a whole number from 0 up, else -1 (no hint). A hint that is not
 * a data index (NaN, a fraction, a negative number, a string) would put a wrong `[item:N]` in a
 * path, so it is dropped and the row falls back to the unhinted path.
 */
export function listItemIndex(value: unknown): number {
  return typeof value === 'number' && Number.isInteger(value) && value >= 0 && value <= 2147483647
    ? value
    : -1;
}
