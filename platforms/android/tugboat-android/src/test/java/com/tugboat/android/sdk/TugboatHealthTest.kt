package com.tugboat.android.sdk

import android.os.Looper
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.Tugboat
import com.tugboat.android.TugboatConfig
import com.tugboat.android.TugboatSinkHealth
import com.tugboat.android.host.FakeEngineTransport
import com.tugboat.android.host.healthOf
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.CopyOnWriteArrayList

/** BLE-678: `Tugboat.health`, the process-wide sink counters. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class TugboatHealthTest {
    private val application = RuntimeEnvironment.getApplication()
    private val config = TugboatConfig(
        collector = CollectorConfig("http://10.0.2.2:3000", "key"),
        app = AppInfo("Sample", "1.0.0", "1", "com.example.sample", "install-1"),
        enabled = true,
    )
    private val transports = CopyOnWriteArrayList<FakeEngineTransport>()

    /** What each engine handle, in start order, reports; a handle past the list reports zeros. */
    private var engineCounts = listOf<TugboatSinkHealth>()

    @Before
    fun setUp() {
        Tugboat.resetForTests()
        Tugboat.openTransportForTesting = {
            FakeEngineTransport().also { transport ->
                engineCounts.getOrNull(transports.size)?.let { transport.healthResponse = healthOf(it.pending, it.accepted, it.dropped) }
                transports.add(transport)
            }
        }
    }

    @After
    fun tearDown() {
        Tugboat.stop()
        idle()
        Tugboat.resetForTests()
    }

    @Test
    fun healthIsZeroBeforeAnySessionAndAnswersOnTheMainThread() {
        val results = CopyOnWriteArrayList<TugboatSinkHealth>()
        val threads = CopyOnWriteArrayList<Thread>()
        Tugboat.health {
            results += it
            threads += Thread.currentThread()
        }
        idle()
        assertEquals(listOf(TugboatSinkHealth(0, 0, 0)), results)
        assertEquals(listOf(Looper.getMainLooper().thread), threads)
    }

    @Test
    fun totalsSurviveARestartAndNeverCountAnEngineTwice() {
        engineCounts = listOf(TugboatSinkHealth(0, 5, 1), TugboatSinkHealth(2, 3, 0))
        Tugboat.start(application, config)
        idle()
        awaitUntil { transports.size == 1 }
        assertEquals(TugboatSinkHealth(0, 5, 1), awaitHealth { it.accepted == 5L })

        Tugboat.restart()
        idle()
        awaitUntil { transports.size == 2 }
        // The first engine's counts stay (live while it drains, then settled); the second's add to them.
        assertEquals(TugboatSinkHealth(2, 8, 1), awaitHealth { it.pending == 2L && it.accepted == 8L })
        // And they hold once the first engine is long gone.
        Thread.sleep(200)
        idle()
        assertEquals(TugboatSinkHealth(2, 8, 1), awaitHealth { true })
    }

    @Test
    fun aThrowingCallbackNeverReachesTheAppAndLaterReadsStillWork() {
        Tugboat.start(application, config)
        idle()
        awaitUntil { transports.size == 1 }
        Tugboat.health { error("app callback failed") }
        idle()
        Tugboat.health { throw OutOfMemoryError("even this") }
        idle()
        val after = awaitHealth { true }
        assertEquals(TugboatSinkHealth(0, 0, 0), after)
    }

    @Test
    fun healthFromAnotherThreadStillAnswersOnTheMainThread() {
        val results = CopyOnWriteArrayList<Pair<TugboatSinkHealth, Thread>>()
        Thread { Tugboat.health { results += it to Thread.currentThread() } }.apply {
            start()
            join()
        }
        awaitUntil { results.isNotEmpty() }
        assertEquals(Looper.getMainLooper().thread, results.single().second)
    }

    /** Reads health until [accept] likes it (the engine thread answers asynchronously). */
    private fun awaitHealth(accept: (TugboatSinkHealth) -> Boolean): TugboatSinkHealth {
        // Answers arrive later, so one list collects them across attempts and the latest one is judged.
        val results = CopyOnWriteArrayList<TugboatSinkHealth>()
        awaitUntil {
            Tugboat.health { results += it }
            idle()
            results.lastOrNull()?.let(accept) == true
        }
        return results.last()
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun awaitUntil(condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 5_000
        while (!condition() && System.currentTimeMillis() < deadline) {
            idle()
            Thread.sleep(10)
        }
        assertTrue("timed out", condition())
    }
}
