package com.tugboat.android.errors

import android.os.Looper
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.ErrorMessages
import com.tugboat.android.ErrorTracking
import com.tugboat.android.Tugboat
import com.tugboat.android.TugboatConfig
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.host.FakeEngineTransport
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList

/** `Tugboat.captureException` and `TugboatConfig.errorTracking` through real sessions on fake engines. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class ErrorTrackingFacadeTest {
    private val application = RuntimeEnvironment.getApplication()
    private val base = TugboatConfig(
        collector = CollectorConfig("http://10.0.2.2:3000", "key"),
        app = AppInfo("Sample", "1.0.0", "7", "com.example.sample", "install-1"),
        enabled = true,
    )
    private val transports = CopyOnWriteArrayList<FakeEngineTransport>()
    private var original: Thread.UncaughtExceptionHandler? = null
    private val chained = CopyOnWriteArrayList<Throwable>()
    private val errorsDir get() = File(application.noBackupFilesDir, "tugboat/errors/v1")

    @Before
    fun setUp() {
        original = Thread.getDefaultUncaughtExceptionHandler()
        Tugboat.resetForTests()
        errorsDir.deleteRecursively()
        Thread.setDefaultUncaughtExceptionHandler { _, throwable -> chained += throwable }
        Tugboat.openTransportForTesting = { FakeEngineTransport().also(transports::add) }
    }

    @After
    fun tearDown() {
        Tugboat.stop()
        idle()
        Tugboat.resetForTests()
        Thread.setDefaultUncaughtExceptionHandler(original)
        errorsDir.deleteRecursively()
    }

    /** `errorTracking` set, autocapture off. */
    private val tracked = base.copy(errorTracking = ErrorTracking())

    @Test
    fun withoutErrorTrackingCaptureExceptionRecordsNothing() {
        Tugboat.start(application, base)
        idle()
        assertNull("not set by default", base.errorTracking)

        Tugboat.captureException(IllegalStateException("checkout failed"))
        @OptIn(TugboatAdapterApi::class)
        TugboatAdapters.captureException(
            listOf(TugboatAdapters.ExceptionPart("Error", "boom", null)),
            mechanism = "js_global",
            handled = false,
            fatal = true,
            buildId = null,
            properties = null,
        )
        idle()

        assertTrue(transports.isNotEmpty())
        assertTrue(transports.flatMap { it.submitted }.none { JSONObject(it).getString("type") == "evidence.error" })
        assertFalse(errorsDir.exists() && errorsDir.listFiles()!!.isNotEmpty())
        assertNull("no hook", UncaughtExceptionHook.current)
    }

    @Test
    fun captureExceptionRecordsAHandledManualErrorWithProperties() {
        Tugboat.start(application, tracked)
        idle()

        Thread {
            Tugboat.captureException(IllegalStateException("checkout failed", RuntimeException("io")), mapOf("orderId" to "o-1"))
        }.apply { start() }.join()

        val input = awaitError().getJSONObject("input")
        assertEquals("error", input.getString("level"))
        assertEquals("keep", input.getString("messages"))
        assertEquals("com.example.sample@1.0.0+7", input.getString("buildId"))
        val exceptions = input.getJSONArray("exceptions")
        assertEquals(2, exceptions.length())
        val first = exceptions.getJSONObject(0)
        assertEquals("java.lang.IllegalStateException", first.getString("type"))
        assertEquals("checkout failed", first.getString("value"))
        assertEquals("manual", first.getJSONObject("mechanism").getString("type"))
        assertTrue(first.getJSONObject("mechanism").getBoolean("handled"))
        assertTrue(first.getJSONObject("stacktrace").getString("raw").startsWith("\tat "))
        assertEquals("java.lang.RuntimeException", exceptions.getJSONObject(1).getString("type"))
        assertEquals("""{"map":[["orderId","o-1"]]}""", input.getJSONObject("properties").toString())
        assertTrue(input.has("atMonoUs"))
    }

    @Test
    fun messagesDropSendsNoMessageAndACustomBuildId() {
        Tugboat.start(application, base.copy(errorTracking = ErrorTracking(messages = ErrorMessages.Drop, buildId = "map-123")))
        idle()

        Tugboat.captureException(IllegalStateException("card 4242 declined"))

        val input = awaitError().getJSONObject("input")
        assertEquals("drop", input.getString("messages"))
        assertEquals("map-123", input.getString("buildId"))
        assertFalse(input.toString(), "4242" in input.toString())
    }

    @Test
    fun captureExceptionRecordsNothingWhileDormantAndNeverThrows() {
        Tugboat.captureException(IllegalStateException("before start"))
        Tugboat.start(application, base.copy(enabled = false))
        idle()
        Tugboat.captureException(IllegalStateException("dormant"))
        Tugboat.captureException(BrokenThrowable())
        idle()
        assertTrue(transports.isEmpty())
    }

    @Test
    fun aThrowableWhoseMessageThrowsIsStillRecorded() {
        Tugboat.start(application, tracked)
        idle()

        Tugboat.captureException(BrokenThrowable())

        val first = awaitError().getJSONObject("input").getJSONArray("exceptions").getJSONObject(0)
        assertEquals(BrokenThrowable::class.java.name, first.getString("type"))
        assertFalse(first.has("value"))
    }

    @Test
    fun autocaptureIsOffByDefault() {
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Tugboat.start(application, tracked)
        idle()
        assertSame(before, Thread.getDefaultUncaughtExceptionHandler())
        assertNull(UncaughtExceptionHook.current)
    }

    @Test
    fun autocaptureRecordsTheUncaughtExceptionToDiskThenChains() {
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Tugboat.start(application, base.copy(errorTracking = ErrorTracking(autocapture = true)))
        idle()
        val hook = Thread.getDefaultUncaughtExceptionHandler() as UncaughtExceptionHook
        assertSame(before, hook.previous)

        val thrown = IllegalStateException("fatal")
        Thread { throw thrown }.apply { start() }.join()

        assertSame(thrown, chained.single())
        val record = errorsDir.listFiles()!!.single { it.name.endsWith(".json") }.readText()
        val input = JSONObject(JSONObject(record).getString("input"))
        assertEquals("fatal", input.getString("level"))
        val mechanism = input.getJSONArray("exceptions").getJSONObject(0).getJSONObject("mechanism")
        assertEquals("uncaught_exception_handler", mechanism.getString("type"))
        assertFalse(mechanism.getBoolean("handled"))
    }

    @Test
    fun aStartAfterStopDoesNotChainTwice() {
        val autocapture = base.copy(errorTracking = ErrorTracking(autocapture = true))
        Tugboat.start(application, autocapture)
        idle()
        val hook = Thread.getDefaultUncaughtExceptionHandler()
        Tugboat.stop()
        idle()
        Tugboat.start(application, autocapture)
        idle()

        assertSame(hook, Thread.getDefaultUncaughtExceptionHandler())
        Thread { throw IllegalStateException("once") }.apply { start() }.join()
        assertEquals(1, chained.size)
        assertEquals(1, errorsDir.listFiles()!!.count { it.name.endsWith(".json") })
    }

    @Test
    fun anUncaughtExceptionWithNoSessionIsOnlyPassedOn() {
        Tugboat.start(application, base.copy(enabled = false, errorTracking = ErrorTracking(autocapture = true)))
        idle()

        Thread { throw IllegalStateException("dormant") }.apply { start() }.join()

        assertEquals(1, chained.size)
        assertFalse(errorsDir.exists() && errorsDir.listFiles()!!.isNotEmpty())
    }

    @Test
    fun theNextLaunchSendsAKeptFatalErrorIntoItsFirstSession() {
        val store = FatalErrors.store(application)
        store.write(FatalRecord("kept-1", "an-earlier-process", System.currentTimeMillis(), FATAL_INPUT))

        Tugboat.start(application, base.copy(errorTracking = ErrorTracking(autocapture = true)))
        idle()

        val sent = awaitError()
        assertEquals(JSONObject(FATAL_INPUT).toString(), sent.getJSONObject("input").toString())
    }

    @OptIn(TugboatAdapterApi::class)
    @Test
    fun anAdapterRecordsAnErrorFromItsParts() {
        Tugboat.start(application, base.copy(errorTracking = ErrorTracking(messages = ErrorMessages.Drop)))
        idle()

        TugboatAdapters.captureException(
            listOf(
                TugboatAdapters.ExceptionPart("TypeError", "card 4242", "    at pay (address at index.android.bundle:1:10)"),
                TugboatAdapters.ExceptionPart("Error", "cause", null),
            ),
            mechanism = "unhandled_rejection",
            handled = false,
            fatal = false,
            buildId = "bundle-7",
            properties = mapOf("step" to "pay"),
        )

        val input = awaitError().getJSONObject("input")
        assertEquals("error", input.getString("level"))
        assertEquals("bundle-7", input.getString("buildId"))
        assertFalse(input.toString(), "4242" in input.toString())
        val exceptions = input.getJSONArray("exceptions")
        assertEquals(2, exceptions.length())
        val first = exceptions.getJSONObject(0)
        assertEquals("TypeError", first.getString("type"))
        assertEquals("unhandled_rejection", first.getJSONObject("mechanism").getString("type"))
        assertFalse(first.getJSONObject("mechanism").getBoolean("handled"))
        assertEquals("    at pay (address at index.android.bundle:1:10)", first.getJSONObject("stacktrace").getString("raw"))
        assertFalse(exceptions.getJSONObject(1).has("stacktrace"))
    }

    @OptIn(TugboatAdapterApi::class)
    @Test
    fun anAdapterFatalErrorIsWrittenToDiskWithTheConfigBuildIdWhenNoneIsGiven() {
        Tugboat.start(application, base.copy(errorTracking = ErrorTracking(autocapture = true)))
        idle()

        TugboatAdapters.captureException(
            listOf(TugboatAdapters.ExceptionPart("Error", "boom", "    at render (index.bundle:1:2)")),
            mechanism = "js_global",
            handled = false,
            fatal = true,
            buildId = " ",
            properties = null,
        )

        val record = errorsDir.listFiles()!!.single { it.name.endsWith(".json") }.readText()
        val input = JSONObject(JSONObject(record).getString("input"))
        assertEquals("fatal", input.getString("level"))
        assertEquals("com.example.sample@1.0.0+7", input.getString("buildId"))
        assertEquals("js_global", input.getJSONArray("exceptions").getJSONObject(0).getJSONObject("mechanism").getString("type"))
    }

    @OptIn(TugboatAdapterApi::class)
    @Test
    fun theUncaughtExceptionFilterPassesAnExceptionOnUnrecorded() {
        Tugboat.start(application, base.copy(errorTracking = ErrorTracking(autocapture = true)))
        idle()
        TugboatAdapters.setUncaughtExceptionFilter { it.message == "rethrown" }

        Thread { throw IllegalStateException("rethrown") }.apply { start() }.join()
        assertEquals(1, chained.size)
        assertFalse(errorsDir.exists() && errorsDir.listFiles()!!.any { it.name.endsWith(".json") })

        TugboatAdapters.setUncaughtExceptionFilter { throw IllegalStateException("filter throws") }
        Thread { throw IllegalStateException("kept") }.apply { start() }.join()
        assertEquals(2, chained.size)
        assertEquals(1, errorsDir.listFiles()!!.count { it.name.endsWith(".json") })
    }

    private fun awaitError(): JSONObject {
        val deadline = System.currentTimeMillis() + 5_000
        while (System.currentTimeMillis() < deadline) {
            idle()
            transports.flatMap { it.submitted }.map(::JSONObject).firstOrNull { it.getString("type") == "evidence.error" }?.let { return it }
            Thread.sleep(10)
        }
        throw AssertionError("no evidence.error submitted: ${transports.flatMap { it.submitted }}")
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private class BrokenThrowable : RuntimeException() {
        override val message: String get() = throw IllegalStateException("getMessage throws")
    }

    private companion object {
        const val FATAL_INPUT =
            """{"level":"fatal","messages":"keep","exceptions":[{"type":"java.lang.IllegalStateException","value":"x","mechanism":{"type":"uncaught_exception_handler","handled":false}}]}"""
    }
}
