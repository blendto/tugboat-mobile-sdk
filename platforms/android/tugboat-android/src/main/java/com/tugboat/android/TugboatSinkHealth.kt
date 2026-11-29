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
 * @property accepted Running total of events and frames the sink took in. It
 *   counts when the sink takes an item in, before anything is sent, so it is
 *   not a count of what the collector confirmed.
 * @property dropped Running total the sink discarded: a full queue, a batch
 *   the collector rejected, and events and frames still queued when a
 *   session's engine was disposed. A request in flight or a lifecycle event
 *   not yet delivered at dispose is not counted.
 */
data class TugboatSinkHealth(
    val pending: Long,
    val accepted: Long,
    val dropped: Long,
)
