package com.tugboat.android.evidence

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The host's side of `evidence.error` (evidence-messages.md 6.4): the cause walk and the exact elision. */
@RunWith(RobolectricTestRunner::class)
class ErrorEncodingTest {
    @Test
    fun theCauseChainStopsAtElevenEntries() {
        var throwable: Throwable = RuntimeException("e0")
        for (index in 1 until 30) throwable = RuntimeException("e$index", throwable)
        val exceptions = ThrowableExceptions.of(throwable, "manual", true, dropMessages = false)
        assertEquals(11, exceptions.size)
        assertEquals((29 downTo 19).map { "e$it" }, exceptions.map { it.value })
    }

    @Test
    fun aCauseCycleStopsTheWalk() {
        val a = CyclicException("a")
        val b = CyclicException("b")
        a.next = b
        b.next = a
        assertEquals(listOf("a", "b"), ThrowableExceptions.of(a, "manual", true, false).map { it.value })
    }

    @Test
    fun theRawStackIsTheFramesWithoutTheHeaderOrCauses() {
        val throwable = IllegalStateException("secret message", RuntimeException("cause"))
        val raw = ThrowableExceptions.rawStack(throwable)!!
        assertFalse(raw, "secret message" in raw)
        assertFalse(raw, "Caused by" in raw)
        assertTrue(raw.lines().filter { it.isNotEmpty() }.all { it.startsWith("\tat ") })
        assertEquals(throwable.stackTrace.size.coerceAtMost(129), raw.count { it == '\n' })
    }

    @Test
    fun aThrowableWithNoFramesHasNoStack() {
        val throwable = RuntimeException("x").apply { stackTrace = emptyArray() }
        assertNull(ThrowableExceptions.rawStack(throwable))
        val json = JSONObject(EngineEvidenceEncoder.error(input(ThrowableExceptions.of(throwable, "manual", true, false))))
        assertFalse(json.getJSONArray("exceptions").getJSONObject(0).has("stacktrace"))
    }

    @Test
    fun aDeepStackReadsAtMost129Frames() {
        val throwable = RuntimeException("deep").apply {
            stackTrace = Array(5_000) { StackTraceElement("C", "m$it", "C.kt", it) }
        }
        assertEquals(129, ThrowableExceptions.rawStack(throwable)!!.count { it == '\n' })
    }

    @Test
    fun theValueIsCutTo1025Units() {
        assertEquals(1025, EngineEvidenceEncoder.errorValuePrefix("v".repeat(5_000)).length)
        assertEquals("short", EngineEvidenceEncoder.errorValuePrefix("short"))
    }

    @Test
    fun theStackIsCutTo129LinesThenToWholeCharactersOf16388Bytes() {
        val lines = (0 until 200).joinToString("") { "line $it\n" }
        assertEquals(129, EngineEvidenceEncoder.rawStackPrefix(lines).count { it == '\n' })

        // Three-byte characters: 5462 * 3 = 16386, a 5463rd would pass 16388.
        val wide = "日".repeat(6_000)
        assertEquals(5_462, EngineEvidenceEncoder.rawStackPrefix(wide).length)

        // A pair is 4 bytes and never split: 16384 ASCII bytes + one pair is 16388.
        val pair = "a".repeat(16_384) + "😀" + "😀"
        assertEquals(16_386, EngineEvidenceEncoder.rawStackPrefix(pair).length)

        // A lone surrogate counts 3 bytes.
        val lone = "a".repeat(16_385) + "\uD800" + "b"
        assertEquals(16_386, EngineEvidenceEncoder.rawStackPrefix(lone).length)
    }

    @Test
    fun dropSendsNoValueAndPropertiesAreAllowAllParameters() {
        val exceptions = listOf(ExceptionInput("T", "user@example.com", "manual", true, null))
        val json = JSONObject(
            EngineEvidenceEncoder.error(
                ErrorInput(ErrorLevel.Error, dropMessages = true, exceptions, "b", linkedMapOf("k" to listOf(1, "x")), 5),
            ),
        )
        assertEquals("drop", json.getString("messages"))
        assertFalse(json.toString(), "user@example.com" in json.toString())
        assertEquals("""{"map":[["k",[1,"x"]]]}""", json.getJSONObject("properties").toString())
        assertEquals(5L, json.getLong("atMonoUs"))
        assertEquals("b", json.getString("buildId"))
    }

    private fun input(exceptions: List<ExceptionInput>) =
        ErrorInput(ErrorLevel.Error, false, exceptions, null, null, null)

    private class CyclicException(message: String) : RuntimeException(message) {
        var next: Throwable? = null
        override val cause: Throwable? get() = next
    }
}
