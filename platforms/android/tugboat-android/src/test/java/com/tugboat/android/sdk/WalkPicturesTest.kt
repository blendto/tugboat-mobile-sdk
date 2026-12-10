package com.tugboat.android.sdk

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Color
import android.view.SurfaceView
import android.widget.FrameLayout
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WalkPicturesTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val dir get() = File(app.getExternalFilesDir(null), WalkPictures.DIR)

    @Before
    fun setUp() {
        WalkPictures.resetForTests(app)
        dir.deleteRecursively()
    }

    @After
    fun tearDown() {
        WalkPictures.resetForTests(app)
        app.applicationInfo.flags = app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE.inv()
    }

    private fun activity(walkPictures: String?, focused: Boolean = true, content: FrameLayout.() -> Unit = {}): Activity {
        val intent = Intent(app, Activity::class.java)
        if (walkPictures != null) intent.putExtra(WalkPictures.EXTRA, walkPictures)
        val controller = Robolectric.buildActivity(Activity::class.java, intent).setup()
        val root = FrameLayout(controller.get()).apply {
            setBackgroundColor(Color.BLUE)
            content()
        }
        controller.get().setContentView(root)
        controller.visible().windowFocusChanged(focused)
        return controller.get()
    }

    private fun walkReceivers() = shadowOf(app).registeredReceivers.filter { it.intentFilter.hasAction(WalkPictures.ACTION) }

    private fun debuggable(on: Boolean) {
        val flags = app.applicationInfo.flags
        app.applicationInfo.flags = if (on) flags or ApplicationInfo.FLAG_DEBUGGABLE else flags and ApplicationInfo.FLAG_DEBUGGABLE.inv()
    }

    /** Asks for one picture of [activity] and waits for its answer files. */
    private fun take(activity: Activity, id: String): JSONObject {
        WalkPictures.resumedActivity = { activity }
        val written = CountDownLatch(1)
        WalkPictures.take(app, id) { written.countDown() }
        repeat(50) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            if (written.await(100, TimeUnit.MILLISECONDS)) return JSONObject(File(dir, "$id.json").readText())
        }
        throw AssertionError("no answer for $id")
    }

    @Test
    fun `a debuggable build listens only when the launch asks, and only for senders holding DUMP`() {
        debuggable(true)
        WalkPictures.onActivityResumed(activity(walkPictures = null))
        assertTrue(walkReceivers().isEmpty())
        WalkPictures.onActivityResumed(activity(walkPictures = "1"))
        val receivers = walkReceivers()
        assertEquals(1, receivers.size)
        assertEquals(WalkPictures.SENDER_PERMISSION, receivers.single().broadcastPermission)
        // Once per process.
        WalkPictures.onActivityResumed(activity(walkPictures = "1"))
        assertEquals(1, walkReceivers().size)
    }

    @Test
    fun `a build that is not debuggable never listens, whatever the launch says`() {
        debuggable(false)
        WalkPictures.onActivityResumed(activity(walkPictures = "1"))
        assertTrue(walkReceivers().isEmpty())
    }

    @Test
    fun `a picture is the window's own pixels as a lossless PNG with its size`() {
        val answer = take(activity(walkPictures = "1"), "w1")
        assertEquals("sdk-native", answer.getString("source"))
        val png = File(dir, "w1.png").readBytes()
        assertEquals(listOf(0x89, 0x50, 0x4E, 0x47), png.take(4).map { it.toInt() and 0xFF })
        assertTrue(answer.getInt("width") > 0 && answer.getInt("height") > 0)
    }

    @Test
    fun `a screen with a visible SurfaceView is refused, never pictured with a hole`() {
        val answer = take(activity(walkPictures = "1") { addView(SurfaceView(context)) }, "w2")
        assertEquals("platform_view", answer.getString("error"))
        assertFalse(File(dir, "w2.png").exists())
    }

    @Test
    fun `another window on top (a dialog, a system prompt) is refused, never pictured as the screen underneath`() {
        val answer = take(activity(walkPictures = "1", focused = false), "w3")
        assertEquals("other_window", answer.getString("error"))
        assertFalse(File(dir, "w3.png").exists())
    }

    @Test
    fun `request ids are short tokens, never paths`() {
        assertTrue(WalkPictures.isRequestId("walk-1_a"))
        listOf(null, "", "../x", "a/b", "x".repeat(65)).forEach { assertFalse(WalkPictures.isRequestId(it)) }
    }
}
