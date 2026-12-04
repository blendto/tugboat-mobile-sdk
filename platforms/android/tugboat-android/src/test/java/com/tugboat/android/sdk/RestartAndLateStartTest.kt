package com.tugboat.android.sdk

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Looper
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.MaskLevel
import com.tugboat.android.Tugboat
import com.tugboat.android.TugboatConfig
import com.tugboat.android.TugboatLifecycleState
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.host.FakeEngineTransport
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLog
import java.util.concurrent.CopyOnWriteArrayList

/** BLE-684: `Tugboat.restart`, and a `start` that runs after the first activity resumed. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class RestartAndLateStartTest {
    private val application = RuntimeEnvironment.getApplication()
    private val config = TugboatConfig(
        collector = CollectorConfig("http://10.0.2.2:3000", "key"),
        app = AppInfo("Sample", "1.0.0", "1", "com.example.sample", "install-1"),
        enabled = true,
    )
    private val transports = CopyOnWriteArrayList<FakeEngineTransport>()

    @Before
    fun setUp() {
        Tugboat.resetForTests()
        ShadowLog.clear()
        Tugboat.openTransportForTesting = { FakeEngineTransport().also(transports::add) }
    }

    @After
    fun tearDown() {
        Tugboat.stop()
        idle()
        Tugboat.resetForTests()
    }

    @Test
    fun restartEndsTheSessionAndStartsANewOneWithAFreshSeed() {
        Tugboat.start(application, config)
        idle()
        Tugboat.setUserId("user-1")
        idle()
        val first = awaitSessionStart(0).getJSONObject("input")

        Tugboat.restart()
        idle()

        val second = awaitSessionStart(1).getJSONObject("input")
        assertNotEquals(first.getString("idSeed"), second.getString("idSeed"))
        awaitUntil { "session.end" in types(transports[0]) }
        // The user id carries over to the new engine.
        awaitUntil { "identity.set" in types(transports[1]) }
        assertEquals(TugboatLifecycleState.ACTIVE, Tugboat.lifecycleState)
    }

    @Test
    fun aRestartFromANewJavaScriptContextAppliesTheNewestMaskLevel() {
        Tugboat.start(application, config.copy(maskLevel = MaskLevel.AllText))
        idle()
        awaitSessionStart(0)
        assertEquals(MaskLevel.AllText, Tugboat.maskLevelForTesting)

        // A reload runs `start` again with another level: the second `start` is ignored, the restart applies it.
        Tugboat.start(application, config.copy(maskLevel = MaskLevel.AllTextAndMedia))
        TugboatAdapters.restartWithMaskLevel(MaskLevel.AllTextAndMedia)
        idle()
        awaitSessionStart(1)
        assertEquals(MaskLevel.AllTextAndMedia, Tugboat.maskLevelForTesting)

        TugboatAdapters.restartWithMaskLevel(MaskLevel.SensitiveInputsOnly)
        idle()
        awaitSessionStart(2)
        assertEquals(MaskLevel.SensitiveInputsOnly, Tugboat.maskLevelForTesting)
    }

    @Test
    fun aMaskLevelSetBeforeStartOrWhileDormantChangesNothingUntilTheNextSession() {
        TugboatAdapters.restartWithMaskLevel(MaskLevel.AllText)
        idle()
        assertEquals(null, Tugboat.maskLevelForTesting)
        assertEquals(0, transports.size)
    }

    @Test
    fun restartKeepsTheActivationRequest() {
        Tugboat.start(application, config.copy(enabled = false))
        Tugboat.activate("req-1")
        idle()
        awaitSessionStart(0)

        Tugboat.restart()
        idle()

        assertEquals("req-1", awaitSessionStart(1).getJSONObject("input").getString("activationRequestId"))
        assertEquals("req-1", Tugboat.activationRequestId)
    }

    @Test
    fun restartWhileDormantDoesNothing() {
        Tugboat.start(application, config.copy(enabled = false))
        idle()
        Tugboat.restart()
        idle()
        assertTrue(transports.isEmpty())
        assertEquals(TugboatLifecycleState.DORMANT, Tugboat.lifecycleState)
    }

    @Test
    fun aLateStartAdoptsTheResumedActivityAndCorrelatesTheLaunch() {
        // The early initializer (or an earlier start) observes; the first activity resumes before `start`.
        TugboatAdapters.install(application)
        Robolectric.buildActivity(
            Activity::class.java,
            Intent().putExtras(Bundle().apply { putString(LaunchExtraKeys.EMIT_SCENE_INVENTORY, "1") }),
        ).setup()
        idle()

        Tugboat.start(application, config)
        idle()

        val seed = awaitSessionStart(0).getJSONObject("input").getString("idSeed")
        val launch = ShadowLog.getLogsForTag(LaunchCorrelation.TAG).map { it.msg }.single { it.startsWith("TUGBOAT_LAUNCH ") }
        assertEquals(IdSeed.sessionId(seed), JSONObject(launch.removePrefix("TUGBOAT_LAUNCH ")).getString("captureSessionId"))
    }

    @Test
    fun aLateStartLetsSetScreenNameTheFirstScreen() {
        TugboatAdapters.install(application)
        TugboatAdapters.setHostNamesScreens(true)
        try {
            Robolectric.buildActivity(Activity::class.java).setup()
            idle()
            Tugboat.start(application, config)
            idle()
            awaitSessionStart(0)

            Tugboat.setScreen("Home")
            idle()

            assertTrue(
                "setScreen found the resumed activity",
                ShadowLog.getLogsForTag("Tugboat").none { it.msg.contains("no resumed activity") },
            )
            awaitUntil { messages(transports[0]).any { it.toString().contains("Home") } }
        } finally {
            TugboatAdapters.setHostNamesScreens(false)
        }
    }

    private fun awaitSessionStart(index: Int): JSONObject {
        awaitUntil { transports.size > index && "session.start" in types(transports[index]) }
        return messages(transports[index]).first { it.getString("type") == "session.start" }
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
