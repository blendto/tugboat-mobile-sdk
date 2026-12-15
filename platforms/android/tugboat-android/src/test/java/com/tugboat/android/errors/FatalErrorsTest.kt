package com.tugboat.android.errors

import com.tugboat.android.evidence.ErrorSettings
import com.tugboat.android.evidence.EvidenceMessages
import com.tugboat.android.host.FakeClock
import com.tugboat.android.host.FakeHttpSender
import com.tugboat.android.host.HostTime
import com.tugboat.android.host.HttpBody
import com.tugboat.android.host.HttpRequest
import com.tugboat.android.host.TransportOutcome
import com.tugboat.android.outbox.Outbox
import com.tugboat.android.outbox.OutboxFixtures
import com.tugboat.android.outbox.OutboxSender
import com.tugboat.android.sdk.SessionMessages
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Fatal errors (evidence-messages.md 6.4): written to disk on the crashing
 * thread, handed to the durable outbox when it is on, and sent by the next
 * launch exactly once.
 */
@RunWith(RobolectricTestRunner::class)
class FatalErrorsTest {
    private val root: File = Files.createTempDirectory("errors").toFile()
    private val store = FatalErrorStore { File(root, "errors") }
    private val clock = FakeClock()
    private val settings = ErrorSettings(dropMessages = false, buildId = "com.example.app@1.0+1")
    private val outboxRoot = OutboxFixtures.tempRoot()
    private val outbox = OutboxFixtures.outbox(outboxRoot, "crashed-process")
    private val http = FakeHttpSender()
    private val sender = OutboxSender(http, outbox, OutboxFixtures.inputs, "0.1.0", frameBytes = { null })
    private val engine = FakeErrorEngine()

    @Before
    fun setUp() = FatalErrorReplay.resetForTests()

    @After
    fun tearDown() {
        engine.shutdown()
        root.deleteRecursively()
        outboxRoot.deleteRecursively()
    }

    @Test
    fun theFatalErrorIsOnDiskWhenRecordReturns() {
        val recorder = FatalErrorRecorder(store, clock, settings, engine, outbox = null, processId = "p-1")
        recorder.record(IllegalStateException("checkout failed", IllegalArgumentException("bad id")))

        val record = store.list().single()
        assertEquals("p-1", record.processId)
        assertNull(record.eventId)
        val input = JSONObject(record.input)
        assertEquals("fatal", input.getString("level"))
        assertEquals("keep", input.getString("messages"))
        assertFalse("the next launch sends it at its own time", input.has("atMonoUs"))
        assertEquals("com.example.app@1.0+1", input.getString("buildId"))
        val exceptions = input.getJSONArray("exceptions")
        assertEquals(2, exceptions.length())
        for (index in 0 until exceptions.length()) {
            val mechanism = exceptions.getJSONObject(index).getJSONObject("mechanism")
            assertEquals("uncaught_exception_handler", mechanism.getString("type"))
            assertFalse(mechanism.getBoolean("handled"))
        }
        assertEquals("java.lang.IllegalStateException", exceptions.getJSONObject(0).getString("type"))
        assertEquals("checkout failed", exceptions.getJSONObject(0).getString("value"))
        assertEquals("raw", exceptions.getJSONObject(0).getJSONObject("stacktrace").getString("type"))
        assertTrue("without the outbox nothing goes to the engine", engine.messages.isEmpty())
    }

    @Test
    fun messagesDropKeepsNoMessageOnDisk() {
        val recorder = FatalErrorRecorder(store, clock, ErrorSettings(true, null), engine, outbox = null, processId = "p-1")
        recorder.record(IllegalStateException("card 4242 declined"))

        val text = File(root, "errors").listFiles()!!.single().readText()
        assertFalse(text, "4242" in text)
        assertEquals("drop", JSONObject(store.list().single().input).getString("messages"))
    }

    @Test
    fun aFileLeftOnDiskIsSentByTheNextLaunchAndThenDeleted() {
        FatalErrorRecorder(store, clock, settings, engine, outbox = null, processId = "crashed").record(IllegalStateException("x"))
        val kept = store.list().single()

        replay(null, "this-process")

        val sent = engine.awaitMessages(1).single()
        assertEquals(EvidenceMessages.ERROR, sent.type)
        assertEquals(kept.input, sent.input)
        engine.awaitIdle()
        assertTrue(store.list().isEmpty())
    }

    @Test
    fun theNextLaunchNeverResendsItsOwnProcessesRecords() {
        FatalErrorRecorder(store, clock, settings, engine, outbox = null, processId = "this-process").record(IllegalStateException("x"))

        replay(null, "this-process")

        assertTrue(engine.messages.isEmpty())
        assertEquals(1, store.list().size)
    }

    @Test
    fun aRecordTheEngineDidNotTakeIsKeptForALaterSession() {
        FatalErrorRecorder(store, clock, settings, engine, outbox = null, processId = "crashed").record(IllegalStateException("x"))
        engine.recordsEvents = false

        replay(null, "next")
        engine.awaitIdle()
        assertEquals(1, store.list().size)

        engine.recordsEvents = true
        replay(null, "next")
        engine.awaitIdle()
        assertTrue(store.list().isEmpty())
        assertEquals(2, engine.messages.count { it.type == EvidenceMessages.ERROR })
    }

    @Test
    fun withTheOutboxTheErrorGoesThroughItAndTheFileIsDeleted() {
        engine.onFlush = { id -> sender.send(OutboxFixtures.events("collector-session-1", "event-0", id)) {} }
        val recorder = FatalErrorRecorder(store, clock, settings, engine, outbox, processId = "crashed", waitMs = 5_000)

        recorder.record(IllegalStateException("boom"))

        assertEquals(listOf(EvidenceMessages.ERROR, SessionMessages.TRANSPORT_FLUSH), engine.messages.map { it.type })
        assertTrue("the outbox holds the batch", outbox.holdsEvent(engine.lastEventId!!))
        assertTrue("no file: the outbox replays it under the crashed session", store.list().isEmpty())
    }

    @Test
    fun aFatalBatchTheCollectorAcceptedIsNotReplayedWhenTheDeleteNeverReachesDisk() {
        // The race seen on devices: the flush's live upload reaches the collector, which accepts it, but the
        // process dies before the answer deletes the outbox entry, so the next launch replays it. The dying
        // process must not upload the batch: the outbox entry is the only copy, sent once by the next launch.
        val answers = CopyOnWriteArrayList<TransportOutcome>()
        engine.onFlush = { id -> sender.send(fatalEvents("collector-session-1", id)) { answers += it } }
        FatalErrorRecorder(store, clock, settings, engine, outbox, processId = "crashed", waitMs = 5_000)
            .record(IllegalStateException("boom"))
        val id = engine.lastEventId!!
        outbox.awaitQueued(5_000)
        // Whatever the crashing process uploaded, the collector accepted; the answer never lands (it died).
        val uploads = http.requests.count { request -> request.bodyText().contains("\"$id\"") }

        val nextOutbox = OutboxFixtures.outbox(outboxRoot, "next-process")
        replay(nextOutbox, "next-process")
        val replays = if (nextOutbox.holdsEvent(id)) 1 else 0

        assertEquals("delivered exactly once", 1, uploads + replays)
        assertEquals("the next launch's outbox replay is that delivery", 1, replays)
        assertTrue(store.list().isEmpty())
        assertEquals(listOf<TransportOutcome>(TransportOutcome.Error), answers)
    }

    @Test
    fun aFatalBatchIsSentAsUsualWhileNoFatalErrorIsBeingHandled() {
        // A later launch sends an earlier fatal error in a session it lives on: nothing holds it.
        sender.send(fatalEvents("collector-session-2", "event-7")) {}
        assertEquals(1, http.requests.size)
    }

    @Test
    fun aDyingProcessSendsBatchesWithoutAFatalErrorAsUsual() {
        outbox.holdFatalSends()
        sender.send(OutboxFixtures.events("collector-session-1", "event-1")) {}
        assertEquals(1, http.requests.size)
    }

    @Test
    fun whenTheWaitEndsFirstTheFileKeepsTheEventIdAndTheNextLaunchDropsItIfTheOutboxHoldsIt() {
        // The flush does not reach the outbox in time (a request was in flight): the file keeps the id.
        val recorder = FatalErrorRecorder(store, clock, settings, engine, outbox, processId = "crashed", waitMs = 50)
        recorder.record(IllegalStateException("boom"))
        val id = engine.lastEventId!!
        assertEquals(id, store.list().single().eventId)

        // The batch landed in the outbox after the wait, before the process died.
        sender.send(OutboxFixtures.events("collector-session-1", id)) {}
        outbox.awaitQueued(5_000)

        val nextOutbox = OutboxFixtures.outbox(outboxRoot, "next-process")
        replay(nextOutbox, "next-process")

        assertEquals("only the crashed process's post", 1, engine.messages.count { it.type == EvidenceMessages.ERROR })
        assertTrue(store.list().isEmpty())
        assertTrue("the outbox replays it", nextOutbox.holdsEvent(id))
    }

    @Test
    fun whenTheWaitEndsFirstAndTheOutboxNeverWroteItTheNextLaunchSendsTheFile() {
        val recorder = FatalErrorRecorder(store, clock, settings, engine, outbox, processId = "crashed", waitMs = 50)
        recorder.record(IllegalStateException("boom"))

        val nextOutbox = OutboxFixtures.outbox(outboxRoot, "next-process")
        replay(nextOutbox, "next-process")
        engine.awaitIdle()

        assertEquals(2, engine.messages.count { it.type == EvidenceMessages.ERROR })
        assertTrue(store.list().isEmpty())
    }

    @Test
    fun onTheEngineThreadNothingWaitsForTheEngine() {
        engine.onEngineThread = true
        val recorder = FatalErrorRecorder(store, clock, settings, engine, outbox, processId = "crashed", waitMs = 5_000)
        val started = System.nanoTime()

        recorder.record(IllegalStateException("boom"))

        assertTrue(TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started) < 1_000)
        assertTrue(engine.messages.isEmpty())
        assertEquals(1, store.list().size)
    }

    @Test
    fun aClosedRecorderRecordsNothing() {
        val recorder = FatalErrorRecorder(store, clock, settings, engine, outbox = null, processId = "p-1")
        recorder.close()
        recorder.record(IllegalStateException("after the session"))
        assertTrue(store.list().isEmpty())
    }

    @Test
    fun oldRecordsAndRecordsPastTheBoundAreDeleted() {
        val now = 10L * FatalErrors.MAX_AGE_MS
        store.write(FatalRecord("old", "p", now - FatalErrors.MAX_AGE_MS - 1, "{}"))
        repeat(FatalErrors.MAX_RECORDS + 2) { index -> store.write(FatalRecord("r$index", "p", now - 1000 + index, "{}")) }

        store.prune(now, FatalErrors.MAX_AGE_MS, FatalErrors.MAX_RECORDS)

        val kept = store.list().map { it.id }
        assertEquals((2 until FatalErrors.MAX_RECORDS + 2).map { "r$it" }, kept)
    }

    @Test
    fun loneSurrogatesSurviveTheFileRoundTrip() {
        val input = "{\"value\":\"a\\ud800b\"}"
        store.write(FatalRecord("s", "p", 1, input))
        assertEquals(input, store.list().single().input)
    }

    /** An events batch with one fatal `error` event [id]. */
    private fun fatalEvents(sessionId: String, id: String) = HttpRequest(
        "http-9", "events", "/v1/events/batch", 15_000,
        HttpBody.Json(
            """{"events":[{"id":"$id","sessionId":"$sessionId","eventType":"error","payload":{"level":"fatal","exceptions":[]}}]}""",
        ),
    )

    private fun HttpRequest.bodyText() = (body as? HttpBody.Json)?.text.orEmpty()

    /** The next launch's replay; its wall clock is the fake one the records were written with. */
    private fun replay(outbox: Outbox?, processId: String) =
        FatalErrorReplay(store, engine, clock, outbox, processId, wallMs = { clock.wallUs / 1000 }).run()

    private data class Message(val type: String, val input: String)

    /**
     * An engine on its own thread: each `evidence.error` is recorded as a new
     * event, and `transport.flush` runs [onFlush] with the last event id, as
     * the engine's `http.send` would reach the outbox.
     */
    private class FakeErrorEngine : ErrorEngine {
        private val thread = Executors.newSingleThreadExecutor()
        val messages = CopyOnWriteArrayList<Message>()

        @Volatile var lastEventId: String? = null

        @Volatile var recordsEvents = true

        @Volatile var onEngineThread = false

        @Volatile var onFlush: (String) -> Unit = {}
        private var nextId = 1

        override val isRunning = true
        override val isEngineThread get() = onEngineThread

        override fun post(type: String, inputJson: String, at: HostTime) {
            messages += Message(type, inputJson)
            thread.execute { if (type == SessionMessages.TRANSPORT_FLUSH) lastEventId?.let(onFlush) }
        }

        override fun postObserved(type: String, inputJson: String, at: HostTime, onRecorded: (List<String>) -> Unit) {
            messages += Message(type, inputJson)
            thread.execute {
                if (recordsEvents) {
                    val id = "event-${nextId++}"
                    lastEventId = id
                    onRecorded(listOf(id))
                } else {
                    onRecorded(emptyList())
                }
            }
        }

        fun awaitMessages(count: Int): List<Message> {
            val deadline = System.currentTimeMillis() + 5_000
            while (messages.size < count && System.currentTimeMillis() < deadline) Thread.sleep(5)
            return messages.toList()
        }

        fun awaitIdle() = thread.submit {}.get(5, TimeUnit.SECONDS)

        fun shutdown() = thread.shutdownNow()
    }
}
