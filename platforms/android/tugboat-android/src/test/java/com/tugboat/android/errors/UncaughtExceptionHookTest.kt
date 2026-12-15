package com.tugboat.android.errors

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList

/** The uncaught exception hook chains to the handler before it, exactly once, whatever recording does. */
class UncaughtExceptionHookTest {
    private var original: Thread.UncaughtExceptionHandler? = null
    private val calls = CopyOnWriteArrayList<String>()
    private val existing = Thread.UncaughtExceptionHandler { _, throwable -> calls += "existing:${throwable.message}" }

    @Before
    fun setUp() {
        original = Thread.getDefaultUncaughtExceptionHandler()
        UncaughtExceptionHook.resetForTests()
        Thread.setDefaultUncaughtExceptionHandler(existing)
    }

    @After
    fun tearDown() {
        UncaughtExceptionHook.resetForTests()
        Thread.setDefaultUncaughtExceptionHandler(original)
    }

    @Test
    fun anUncaughtExceptionIsRecordedThenPassedToTheExistingHandler() {
        UncaughtExceptionHook.onUncaught = { throwable -> calls += "recorded:${throwable.message}" }
        assertTrue(UncaughtExceptionHook.install())

        throwOnNewThread(IllegalStateException("boom"))

        assertEquals(listOf("recorded:boom", "existing:boom"), calls)
    }

    @Test
    fun aSecondInstallDoesNotChainTwice() {
        UncaughtExceptionHook.onUncaught = { calls += "recorded" }
        assertTrue(UncaughtExceptionHook.install())
        val hook = Thread.getDefaultUncaughtExceptionHandler()
        assertFalse(UncaughtExceptionHook.install())
        assertSame(hook, Thread.getDefaultUncaughtExceptionHandler())
        assertSame(existing, (hook as UncaughtExceptionHook).previous)

        throwOnNewThread(IllegalStateException("once"))

        assertEquals(listOf("recorded", "existing:once"), calls)
    }

    @Test
    fun aSecondInstallAfterAnotherSdkWrappedTheHookAddsNoLink() {
        UncaughtExceptionHook.onUncaught = { calls += "recorded" }
        UncaughtExceptionHook.install()
        val hook = Thread.getDefaultUncaughtExceptionHandler()!!
        val other = Thread.UncaughtExceptionHandler { thread, throwable ->
            calls += "other"
            hook.uncaughtException(thread, throwable)
        }
        Thread.setDefaultUncaughtExceptionHandler(other)

        assertFalse(UncaughtExceptionHook.install())
        assertSame(other, Thread.getDefaultUncaughtExceptionHandler())
        throwOnNewThread(IllegalStateException("x"))

        assertEquals(listOf("other", "recorded", "existing:x"), calls)
    }

    @Test
    fun aRecordingFailureStillPassesTheExceptionOn() {
        UncaughtExceptionHook.onUncaught = { throw OutOfMemoryError("recording failed") }
        UncaughtExceptionHook.install()

        throwOnNewThread(IllegalArgumentException("kept"))

        assertEquals(listOf("existing:kept"), calls)
    }

    @Test
    fun theHookNeverChangesTheExceptionItPassesOn() {
        val received = CopyOnWriteArrayList<Throwable>()
        Thread.setDefaultUncaughtExceptionHandler { _, throwable -> received += throwable }
        UncaughtExceptionHook.onUncaught = {}
        UncaughtExceptionHook.install()
        val thrown = IllegalStateException("same")

        throwOnNewThread(thrown)

        assertSame(thrown, received.single())
    }

    private fun throwOnNewThread(throwable: Throwable) {
        Thread { throw throwable }.apply {
            start()
            join(5_000)
        }
    }
}
