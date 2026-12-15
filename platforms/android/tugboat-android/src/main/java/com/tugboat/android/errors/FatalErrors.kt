package com.tugboat.android.errors

import android.content.Context
import android.util.Log
import com.tugboat.android.evidence.EngineEvidenceEncoder
import com.tugboat.android.evidence.ErrorLevel
import com.tugboat.android.evidence.ErrorMechanisms
import com.tugboat.android.evidence.ErrorInput
import com.tugboat.android.evidence.ErrorSettings
import com.tugboat.android.evidence.ExceptionInput
import com.tugboat.android.evidence.EvidenceMessages
import com.tugboat.android.host.EngineHost
import com.tugboat.android.host.HostClock
import com.tugboat.android.host.HostTime
import com.tugboat.android.outbox.Outbox
import com.tugboat.android.outbox.OutboxCapture
import com.tugboat.android.outbox.OutboxLane
import com.tugboat.android.sdk.SessionMessages
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** The engine as the fatal error path uses it; [EngineHost] in the SDK. */
internal interface ErrorEngine {
    val isRunning: Boolean

    /** The caller is the engine thread: waiting for the engine there would never end. */
    val isEngineThread: Boolean

    fun post(type: String, inputJson: String, at: HostTime)

    /** [onRecorded] gets the ids of the events recorded for the message, on the engine thread. */
    fun postObserved(type: String, inputJson: String, at: HostTime, onRecorded: (List<String>) -> Unit)

    companion object {
        fun of(host: EngineHost) = object : ErrorEngine {
            override val isRunning get() = host.isRunning
            override val isEngineThread get() = host.isEngineThread
            override fun post(type: String, inputJson: String, at: HostTime) = host.post(type, inputJson, at)
            override fun postObserved(type: String, inputJson: String, at: HostTime, onRecorded: (List<String>) -> Unit) =
                host.postObserved(type, inputJson, at, onRecorded)
        }
    }
}

/** Process-wide pieces of fatal error tracking. */
internal object FatalErrors {
    /** Random per process: the next launch never re-sends the records of the process that is running. */
    val processId: String = UUID.randomUUID().toString()

    /** A record older than this is deleted unsent (the outbox's default max age). */
    const val MAX_AGE_MS = 72L * 60 * 60 * 1000

    /** At most this many records are kept (a crash loop keeps the newest). */
    const val MAX_RECORDS = 10

    /** How long the uncaught exception handler waits for the outbox to write the error. */
    const val OUTBOX_WAIT_MS = 1_000L

    @Volatile
    private var store: FatalErrorStore? = null

    fun store(context: Context): FatalErrorStore = store ?: synchronized(this) {
        store ?: FatalErrorStore { File(context.noBackupFilesDir, "tugboat/errors/v1") }.also { store = it }
    }

    /** JVM tests only. */
    internal fun resetForTests(replacement: FatalErrorStore? = null) {
        store = replacement
        FatalErrorReplay.resetForTests()
    }
}

/**
 * Records an uncaught exception for one running session (ADR 0011,
 * evidence-messages.md 6.4), on the crashing thread, before the chain goes on:
 *
 * 1. The `evidence.error` input (`fatal`, `uncaught_exception_handler`, not
 *    handled) is written to [store] synchronously.
 * 2. With the durable outbox on ([outbox] not null), it is also posted to the
 *    running engine with `transport.flush`, and the thread waits up to
 *    [waitMs] for the outbox to write the batch that holds it. This process
 *    never sends that batch ([Outbox.holdFatalSends]): it would die before
 *    deleting the entry, and the next launch would send it again. The next
 *    launch's outbox replay sends it once, with the crashed session's id and
 *    time, and the file is deleted. When the wait ends first, the file keeps
 *    the event's id, and the next launch drops it if the outbox holds that id.
 * 3. Any file left is sent by [FatalErrorReplay] into the next launch's
 *    first session.
 *
 * Nothing here needs the main looper (the handler may run on the main
 * thread), and nothing waits on the engine or outbox thread itself.
 */
internal class FatalErrorRecorder(
    private val store: FatalErrorStore,
    private val clock: HostClock,
    private val settings: ErrorSettings,
    private val engine: ErrorEngine,
    private val outbox: Outbox?,
    private val processId: String = FatalErrors.processId,
    private val waitMs: Long = FatalErrors.OUTBOX_WAIT_MS,
) {
    @Volatile
    private var closed = false

    /** The session ended: nothing more is recorded for it. */
    fun close() {
        closed = true
    }

    fun record(throwable: Throwable) {
        if (closed) return
        val at = clock.now()
        val input = settings.input(
            throwable,
            ErrorLevel.Fatal,
            ErrorMechanisms.UNCAUGHT_EXCEPTION_HANDLER,
            handled = false,
            properties = null,
            atMonoUs = null,
        )
        record(input, at)
    }

    /**
     * A fatal error a host adapter built from its parts (a fatal React Native
     * JavaScript error, before React Native ends the process), on the same
     * path as an uncaught exception: on disk first, then through the outbox
     * when it is on. [buildId] null or blank is the config's.
     */
    fun record(exceptions: List<ExceptionInput>, buildId: String?) {
        if (closed || exceptions.isEmpty()) return
        val at = clock.now()
        record(settings.input(exceptions, ErrorLevel.Fatal, buildId, properties = null, atMonoUs = null), at)
    }

    private fun record(input: ErrorInput, at: HostTime) {
        val inputJson = EngineEvidenceEncoder.error(input)
        val record = FatalRecord(UUID.randomUUID().toString(), processId, at.wallUs / 1000, inputJson)
        if (!store.write(record)) log("could not write the fatal error to disk")
        val box = outbox ?: return
        if (!engine.isRunning || engine.isEngineThread || Thread.currentThread().name.startsWith(OUTBOX_THREAD)) return
        deliverThroughOutbox(record, at, box)
    }

    private fun deliverThroughOutbox(record: FatalRecord, at: HostTime, box: Outbox) {
        val eventId = AtomicReference<String?>()
        val answered = AtomicReference<Boolean>(false)
        val bodies = ConcurrentLinkedQueue<ByteArray>()
        val signal = Semaphore(0)
        val listener: (OutboxCapture) -> Unit = { capture ->
            val body = capture.body
            if (capture.lane == OutboxLane.EVENTS && body != null) {
                bodies.add(body)
                signal.release()
            }
        }
        box.addWriteListener(listener)
        // Only the next launch sends the batch that holds the error: this process dies before it could delete
        // the entry once the collector accepted it.
        box.holdFatalSends()
        try {
            engine.postObserved(EvidenceMessages.ERROR, record.input, at) { ids ->
                eventId.set(ids.firstOrNull())
                answered.set(true)
                signal.release()
            }
            engine.post(SessionMessages.TRANSPORT_FLUSH, "{}", clock.now())
            val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(waitMs)
            var written = false
            while (!written) {
                val id = eventId.get()
                if (answered.get() && id == null) break
                if (id != null) written = bodies.any { String(it, Charsets.UTF_8).contains("\"$id\"") }
                if (written) break
                val left = deadline - System.nanoTime()
                if (left <= 0 || !signal.tryAcquire(left, TimeUnit.NANOSECONDS)) break
            }
            val id = eventId.get()
            when {
                written -> store.delete(record.id)
                id != null -> store.write(record.copy(eventId = id))
            }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        } finally {
            box.removeWriteListener(listener)
        }
    }

    private companion object {
        const val OUTBOX_THREAD = "tugboat-outbox"
    }
}

/**
 * Sends the fatal errors earlier processes kept ([FatalErrorRecorder]) into
 * a session of this one. [run] runs once a session has posted
 * `session.start`: on the outbox drainer's thread before its first pass
 * when the outbox is on (so a record whose event the outbox holds is
 * dropped before the replay could send and delete that entry), else on its
 * own thread. Each record is posted as `evidence.error` at the current time,
 * so it takes this session's id, time, and screen (a v1 limit), and is
 * deleted once the engine records it.
 */
internal class FatalErrorReplay(
    private val store: FatalErrorStore,
    private val engine: ErrorEngine,
    private val clock: HostClock,
    private val outbox: Outbox?,
    private val processId: String = FatalErrors.processId,
    private val wallMs: () -> Long = System::currentTimeMillis,
) {
    fun run() {
        store.prune(wallMs(), FatalErrors.MAX_AGE_MS, FatalErrors.MAX_RECORDS)
        for (record in store.list()) {
            if (record.processId == processId) continue
            // A record a session of this process is sending is not sent again by the next.
            if (!inFlight.add(record.id)) continue
            val eventId = record.eventId
            if (eventId != null && outbox?.holdsEvent(eventId) == true) {
                store.delete(record.id)
                continue
            }
            if (!engine.isRunning) {
                inFlight.remove(record.id)
                return
            }
            engine.postObserved(EvidenceMessages.ERROR, record.input, clock.now()) { ids ->
                if (ids.isNotEmpty()) store.delete(record.id) else inFlight.remove(record.id)
            }
        }
    }

    companion object {
        private val inFlight: MutableSet<String> = ConcurrentHashMap.newKeySet()

        internal fun resetForTests() = inFlight.clear()

        /** Runs [replay] on its own short-lived thread. */
        fun runInBackground(replay: FatalErrorReplay) {
            try {
                Thread({ guarded { replay.run() } }, "tugboat-errors").apply {
                    isDaemon = true
                    start()
                }
            } catch (_: Throwable) {
                // No thread, no replay: the records wait for the next session.
            }
        }

        fun guarded(block: () -> Unit) {
            try {
                block()
            } catch (failure: Throwable) {
                log("fatal error replay failed: ${failure.javaClass.simpleName}")
            }
        }
    }
}

private fun log(line: String) {
    try {
        Log.w("Tugboat", line)
    } catch (_: Throwable) {
        // Logging must not throw either.
    }
}
