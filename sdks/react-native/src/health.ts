/**
 * Counts of pending, accepted and dropped capture deliveries: the fields and meaning of Flutter's
 * `TugboatSinkHealth`, and of `TugboatSinkHealth` in `tugboat-android` and the Swift `Tugboat`.
 *
 * Totals are for the whole process and survive a session ending and a new one starting (a new
 * activation, or a reload of the JavaScript context); they restart only with the app process.
 */
export interface TugboatSinkHealth {
  /** Events and frames the sink holds now: queued, waiting for a retry, or in a request. */
  pending: number;
  /** Running total of events and frames the sink took in (counted before anything is sent, not confirmed by the collector). */
  accepted: number;
  /** Running total the sink discarded: a full queue, a rejected batch, events and frames still queued at dispose. */
  dropped: number;
}

const ZERO: TugboatSinkHealth = { pending: 0, accepted: 0, dropped: 0 };

function count(value: unknown): number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.trunc(value) : 0;
}

/** The three counts of whatever native answered; a missing or malformed field is zero. */
export function sinkHealthFrom(raw: unknown): TugboatSinkHealth {
  if (raw == null || typeof raw !== 'object') return { ...ZERO };
  const fields = raw as Record<string, unknown>;
  return { pending: count(fields.pending), accepted: count(fields.accepted), dropped: count(fields.dropped) };
}

/**
 * Reads the sink health through `native` (null where the module is not linked). Never rejects and
 * never throws: where native cannot answer, the answer is zero (`warn` says why, once).
 */
export async function readSinkHealth(
  native: { health(): Promise<unknown> } | null | undefined,
  warn: (message: string, error?: unknown) => void,
): Promise<TugboatSinkHealth> {
  try {
    if (native == null) {
      warn('[Tugboat] health: the native module is not linked; answering zeros.');
      return { ...ZERO };
    }
    return sinkHealthFrom(await native.health());
  } catch (e) {
    warn('[Tugboat] health failed', e);
    return { ...ZERO };
  }
}
