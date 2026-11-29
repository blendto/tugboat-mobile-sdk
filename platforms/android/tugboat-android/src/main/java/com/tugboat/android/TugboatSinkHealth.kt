package com.tugboat.android

/**
 * Counts of pending, accepted and dropped capture deliveries: the fields and
 * meaning of Flutter's `TugboatSinkHealth`. Read it with [Tugboat.health].
 *
 * Totals are for the whole process and survive a session ending and a new one
 * starting (a new activation, [Tugboat.restart]); they restart only with the
 * process.
 *
 * @property pending Events and frames the sink holds now: queued, waiting for
 *   a retry, or in a request that has not finished.
 * @property accepted Running total the collector confirmed.
 * @property dropped Running total the SDK discarded or gave up on (a full
 *   queue, a rejected batch, or work still unconfirmed when a session's
 *   engine was disposed).
 */
data class TugboatSinkHealth(
    val pending: Long,
    val accepted: Long,
    val dropped: Long,
)
