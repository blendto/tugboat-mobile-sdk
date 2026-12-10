package com.tugboat.android.capture

import android.app.Application
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.TugboatConfig
import com.tugboat.android.engine.EngineStatus
import com.tugboat.android.engine.JniEngineTransport
import com.tugboat.android.host.CaptureRequestEffect
import com.tugboat.android.host.EngineMessage
import com.tugboat.android.host.HostMessages
import com.tugboat.android.host.HostTime
import com.tugboat.android.sdk.DeviceSnapshot
import com.tugboat.android.sdk.EngineConfiguration
import com.tugboat.android.sdk.HostMetadata
import com.tugboat.android.sdk.SessionMessages
import com.tugboat.android.views.facts.FactTypes
import com.tugboat.android.views.input.GestureConfig
import com.tugboat.android.views.mask.MaskCoverage
import com.tugboat.android.views.mask.MaskMode
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * BLE-625 on the real `libtugboat_engine.so`: the `surface` fact
 * [SurfaceReporter] posts on a rotation makes the engine ask for a forced
 * capture of the new boundary generation, which the host parses as any
 * other `capture.request`. Answered with the landscape boundary, it is the
 * before-frame of the first tap after the rotation, which has a position.
 */
@RunWith(AndroidJUnit4::class)
class SurfaceChangeEngineTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
    private val transport = checkNotNull(JniEngineTransport.open()) { "libtugboat_engine.so must load" }
    private val portrait = BoundaryRect(0.0, 0.0, 412.0, 915.0)
    private val landscape = BoundaryRect(0.0, 0.0, 915.0, 412.0)
    private val surfaces = mutableListOf<String>()
    private val reporter = SurfaceReporter { surfaces += it }
    private var monoUs = 5_000_000L
    private val timers = mutableMapOf<String, Long>()
    private val captures = mutableListOf<CaptureRequestEffect>()
    private val events = mutableListOf<JSONObject>()
    private var frameNo = 0

    @Before
    fun setUp() {
        val app = AppInfo("Surface", "1.0", "1", "com.tugboat.surface", "install-surface")
        val config = TugboatConfig(CollectorConfig("http://127.0.0.1:9", "key"), app)
        val device = DeviceSnapshot.read(context)
        val metadata = HostMetadata(app, device)
        val configure = EngineConfiguration.build(config, metadata, GestureConfig.from(context)).toString()
        send(EngineMessage(SessionMessages.ENGINE_CONFIGURE, configure, at = null))
        val start = SessionMessages.sessionStart(device, metadata, 0, activationRequestId = null, explorationRunId = null)
        send(SessionMessages.SESSION_START, start)
        reporter.observe(portrait)
        send(SurfaceReporter.FACT_TYPE, surfaces.last())
        answer(captures.removeAt(0), portrait)
    }

    @After
    fun tearDown() = transport.close()

    @Test
    fun aRotationAsksForAForcedCaptureOfTheNewGeneration() {
        assertTrue("the first report asks for nothing: $captures", captures.isEmpty())

        reporter.observe(landscape)
        send(SurfaceReporter.FACT_TYPE, surfaces.last())

        val request = captures.single()
        assertTrue(request.force)
        assertEquals("manual", request.trigger)
    }

    @Test
    fun theFirstTapAfterARotationHasALandscapePosition() {
        reporter.observe(landscape)
        send(SurfaceReporter.FACT_TYPE, surfaces.last())
        answer(captures.removeAt(0), landscape)

        // Top right of the landscape window: x > 412 is outside the portrait boundary.
        send(FactTypes.POINTER, pointer("down", 700.0, 40.0))
        run(forMs = 40)
        send(FactTypes.POINTER, pointer("up", 700.0, 40.0))
        run(forMs = 5000)

        val tap = events.single { it.optString("type") == "interaction" }
        assertNotNull("the rotation frame is the tap's before-frame: $tap", tap.optString("beforeFrame", null))
        val position = tap.getJSONObject("data").getJSONObject("payload").getJSONObject("position")
        assertEquals(700.0 / 915.0, position.getDouble("xNorm"), 1e-9)
        assertEquals(40.0 / 412.0, position.getDouble("yNorm"), 1e-9)
    }

    private fun pointer(phase: String, x: Double, y: Double): String =
        JSONObject().put("pointerId", 1).put("phase", phase).put("x", x).put("y", y).put("device", "touch").toString()

    private fun now() = HostTime(monoUs, 1_791_712_345_678_901L + monoUs)

    private fun send(type: String, input: String) = send(EngineMessage(type, input, now()))

    /** Submits [message] and records its events, timers, and capture requests; answers nothing itself. */
    private fun send(message: EngineMessage) {
        val response = transport.submit(message.toJson().toByteArray(Charsets.UTF_8))
        val text = response.text()
        assertEquals(text, EngineStatus.OK, response.status)
        val document = JSONObject(text)
        document.optJSONArray("records")?.let { records ->
            for (i in 0 until records.length()) records.getJSONObject(i).optJSONObject("event")?.let { events += it }
        }
        document.optJSONArray("effects")?.let { effects ->
            for (i in 0 until effects.length()) {
                val effect = effects.getJSONObject(i)
                when (effect.getString("type")) {
                    "timer.schedule" -> timers[effect.getString("timerId")] = effect.getLong("atMonoUs")
                    "timer.cancel" -> timers.remove(effect.getString("timerId"))
                    "capture.request" -> captures += CaptureRequestEffect.from(effect)
                }
            }
        }
    }

    /** Answers [request] with a captured frame drawn under [boundary]. */
    private fun answer(request: CaptureRequestEffect, boundary: BoundaryRect) {
        monoUs += 1000
        frameNo += 1
        val frame = CapturedFrame(
            handle = "frame-$frameNo", width = 1080, height = 2400, contentHash = "sha-$frameNo", masked = true,
            byteLength = 4, captureMicros = 1000, dHash = "%016x".format(frameNo), structureSignature = "s$frameNo",
            maskCoverage = MaskCoverage(MaskMode.Precise), hasRegionHosts = false,
        )
        val captured = CaptureAnswer.Captured(request.requestId, frame, boundary, CaptureTimingsMicros())
        send(HostMessages.CAPTURE_RESULT, captured.toInputJson())
    }

    /** Advances the clock by [forMs], firing due timers and answering each capture under the landscape boundary. */
    private fun run(forMs: Long) {
        val until = monoUs + forMs * 1000
        while (true) {
            while (captures.isNotEmpty()) answer(captures.removeAt(0), landscape)
            val next = timers.minByOrNull { it.value }?.takeIf { it.value <= until } ?: break
            timers.remove(next.key)
            monoUs = maxOf(monoUs, next.value)
            send(HostMessages.TIMER_FIRED, HostMessages.timerFiredInput(next.key))
        }
        monoUs = until
    }
}
