package com.tugboat.android.host

import android.util.Log
import java.util.concurrent.atomic.AtomicInteger

/**
 * Sink counters for the whole process, across engine handles, as Dart's
 * `TugboatSinkLedger`.
 *
 * Every [EngineHost] owns one engine handle, and a handle's counters die with
 * it. Each activation builds a new host, and a stopped one can still be
 * draining its last `session_end` post, so health that read only the current
 * host would fall back to zero at every activation and hide what a stopped
 * host lost. A host registers here, reports the counts it reads, and when it
 * shuts down its final `accepted` and `dropped` fold into the settled totals
 * (`pending` is zero then: the engine discards or reports what it still held).
 * Thread-safe; hosts call it from their engine threads.
 */
internal class SinkLedger {
    private val lock = Any()
    private var settledAccepted = 0L
    private var settledDropped = 0L
    private val live = LinkedHashMap<EngineHost, SinkHealth>()

    fun register(host: EngineHost) {
        synchronized(lock) { live[host] = SinkHealth(0, 0, 0) }
    }

    /** The latest counts [host]'s engine reported. A host that already retired is ignored. */
    fun update(host: EngineHost, health: SinkHealth) {
        synchronized(lock) { if (live.containsKey(host)) live[host] = health }
    }

    /**
     * [host] is gone: its [last] counts (else the latest it reported) become
     * settled totals and it holds nothing.
     */
    fun retire(host: EngineHost, last: SinkHealth?) {
        synchronized(lock) {
            val known = live.remove(host) ?: return
            val final = last ?: known
            settledAccepted += final.accepted
            settledDropped += final.dropped
        }
    }

    /** Settled totals plus every live host's latest known counts. */
    fun total(): SinkHealth = synchronized(lock) {
        var pending = 0L
        var accepted = settledAccepted
        var dropped = settledDropped
        for (health in live.values) {
            pending += health.pending
            accepted += health.accepted
            dropped += health.dropped
        }
        SinkHealth(pending, accepted, dropped)
    }

    /**
     * Asks every live host's engine for its counts, then calls [onResult]
     * with [total]: on the last engine thread to answer, or on the calling
     * thread when no host runs. A throwing [onResult] is logged, never
     * rethrown, so it cannot reach a host's engine thread or the caller.
     */
    fun read(onResult: (SinkHealth) -> Unit) {
        val hosts = synchronized(lock) { live.keys.toList() }
        if (hosts.isEmpty()) return deliver(onResult)
        val remaining = AtomicInteger(hosts.size)
        hosts.forEach { host ->
            host.readSinkHealth { if (remaining.decrementAndGet() == 0) deliver(onResult) }
        }
    }

    private fun deliver(onResult: (SinkHealth) -> Unit) {
        try {
            onResult(total())
        } catch (failure: Throwable) {
            try {
                Log.e("TugboatEngine", "sink health callback failed", failure)
            } catch (_: Throwable) {
                // Logging must not throw into the app either.
            }
        }
    }

    /** Forgets everything; JVM tests only. */
    fun resetForTests() {
        synchronized(lock) {
            settledAccepted = 0
            settledDropped = 0
            live.clear()
        }
    }

    companion object {
        /** The process-wide ledger every host reports to unless a test passes its own. */
        val process = SinkLedger()
    }
}
