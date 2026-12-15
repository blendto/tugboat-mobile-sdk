package com.tugboat.reactnative

import com.facebook.react.common.JavascriptException
import com.tugboat.android.AppInfo
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.concurrent.CopyOnWriteArrayList

/** JavaScript errors from their parts (BLE-658): the `errorTracking` options, the bridge input, and the rethrow filter. */
@OptIn(TugboatAdapterApi::class)
@RunWith(RobolectricTestRunner::class)
class ReactNativeErrorsTest {
    private val app = AppInfo("Shop", "2.4.0", "240", "com.example.shop", "install-1")

    @After
    fun tearDown() {
        ReactNativeErrors.configure(ReactNativeErrors.Options.OFF, app)
    }

    @Test
    fun optionsAreOffUnlessABooleanTrueAndAnUnknownMessagesValueDrops() {
        assertNull("not set: error tracking is off", ReactNativeErrors.Options.of(null as Map<String, Any?>?))
        val options = ReactNativeErrors.Options.of(
            mapOf(
                "autocapture" to mapOf("uncaughtExceptions" to true, "unhandledRejections" to "yes"),
                "messages" to "Drop",
                "buildId" to "  ota-7 ",
            ),
        )!!
        assertTrue(options.uncaughtExceptions)
        assertFalse(options.unhandledRejections)
        assertTrue(options.dropMessages)
        assertEquals("ota-7", options.buildId)
        assertFalse(ReactNativeErrors.Options.of(mapOf("messages" to "keep"))!!.dropMessages)
    }

    @Test
    fun theBuildIdIsTheConfigsElseTheAppRelease() {
        ReactNativeErrors.configure(ReactNativeErrors.Options.OFF, app)
        assertEquals("com.example.shop@2.4.0+240", ReactNativeErrors.buildId)
        ReactNativeErrors.configure(ReactNativeErrors.Options.OFF.copy(buildId = "ota-7"), app)
        assertEquals("ota-7", ReactNativeErrors.buildId)
    }

    @Test
    fun anErrorFromJavaScriptIsRecordedWithItsPartsMechanismAndBuildId() {
        ReactNativeErrors.configure(ReactNativeErrors.Options.OFF, app)
        val posts = CopyOnWriteArrayList<Pair<String, String>>()
        TugboatAdapters.tapEvidenceForTesting { type, input -> posts += type to input }.use {
            val recorded = ReactNativeErrors.capture(
                mapOf(
                    "exceptions" to listOf(
                        mapOf("type" to "TypeError", "value" to "x is undefined", "stack" to "    at pay (index.android.bundle:1:2)"),
                        mapOf("type" to "Error", "value" to "cause"),
                        mapOf("type" to " ", "value" to "no type: left out"),
                        "not a map",
                    ),
                    "mechanism" to "unhandled_rejection",
                    "handled" to false,
                    "fatal" to false,
                    "properties" to mapOf("step" to "pay", "attempt" to 2.0, "ratio" to 0.5, "lines" to listOf(1.0)),
                ),
            )
            assertTrue(recorded)
        }
        val (type, inputJson) = posts.single()
        assertEquals("evidence.error", type)
        val input = JSONObject(inputJson)
        assertEquals("error", input.getString("level"))
        assertEquals("com.example.shop@2.4.0+240", input.getString("buildId"))
        val exceptions = input.getJSONArray("exceptions")
        assertEquals(2, exceptions.length())
        val first = exceptions.getJSONObject(0)
        assertEquals("TypeError", first.getString("type"))
        assertEquals("x is undefined", first.getString("value"))
        assertEquals("unhandled_rejection", first.getJSONObject("mechanism").getString("type"))
        assertFalse(first.getJSONObject("mechanism").getBoolean("handled"))
        assertEquals("    at pay (index.android.bundle:1:2)", first.getJSONObject("stacktrace").getString("raw"))
        assertEquals(
            """{"map":[["step","pay"],["attempt",2],["ratio",{"double":0.5}],["lines",[1]]]}""",
            input.getJSONObject("properties").toString(),
        )
    }

    @Test
    fun nothingWithoutExceptionsIsRecorded() {
        assertFalse(ReactNativeErrors.capture(mapOf("exceptions" to emptyList<Any>(), "mechanism" to "manual")))
        assertFalse(ReactNativeErrors.capture(emptyMap()))
        assertNull(ReactNativeErrors.parts("x").firstOrNull())
    }

    @Test
    fun reactNativesRethrowOfAJavaScriptErrorIsSkippedOnlyWhileTheJavaScriptHandlerRecords() {
        val rethrow = JavascriptException("TypeError: x is undefined")
        val wrapped = RuntimeException("host", rethrow)
        assertFalse(ReactNativeErrors.isReactNativeRethrow(rethrow))

        ReactNativeErrors.configure(ReactNativeErrors.Options.OFF.copy(uncaughtExceptions = true), app)
        assertTrue(ReactNativeErrors.isReactNativeRethrow(rethrow))
        assertTrue(ReactNativeErrors.isReactNativeRethrow(wrapped))
        assertFalse(ReactNativeErrors.isReactNativeRethrow(IllegalStateException("native crash")))
    }
}
