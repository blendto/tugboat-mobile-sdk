package com.tugboat.android.sdk

import android.app.Activity
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import com.tugboat.android.views.navigation.NavigationObservation
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Pictures of the app's own screen for a Device Farm walk, on request (spellings match the Flutter plugin).
 *
 * A walk launches a debuggable build with the intent extra `tugboat_walk_pictures=1`; a build that is not debuggable
 * never listens. While on, `adb shell am broadcast -a com.tugboat.WALK_PICTURE -p <package> --es requestId <id>` asks for
 * one picture: a `PixelCopy` of the resumed activity's window (API 26+), its own pixels only, so no system bars, at full
 * scale, lossless PNG, no masks. Only a sender holding DUMP may ask (the adb shell has it; apps cannot get it). The answer
 * is `<external files dir>/tugboat/walk-pictures/<id>.png` and `<id>.json` (`width`, `height`, `source: "sdk-native"`),
 * or `<id>.json` with `error` alone: `other_window` when the activity's window does not have focus (a `Dialog`, a
 * focusable `PopupWindow`, a system prompt or the notification shade is on top; each is its own window, which the copy
 * leaves out; the keyboard does not take focus); `platform_view` when a visible `SurfaceView` (video, maps, camera) is
 * on screen, whose pixels the window copy leaves out; `no_activity`, `unsupported` (below API 26) or `capture_failed`.
 * The walk then takes its own screen picture.
 */
internal object WalkPictures {
    const val EXTRA = "tugboat_walk_pictures"
    const val ACTION = "com.tugboat.WALK_PICTURE"
    const val SENDER_PERMISSION = "android.permission.DUMP"
    const val DIR = "tugboat/walk-pictures"
    const val SOURCE = "sdk-native"

    private val REQUEST_ID = Regex("^[A-Za-z0-9_-]{1,64}$")
    private val writer = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var receiver: BroadcastReceiver? = null

    /** The activity a request is answered from (`NavigationObservation.resumedActivity`). */
    internal var resumedActivity: () -> Activity? = { NavigationObservation.resumedActivity() }

    fun isRequestId(id: String?): Boolean = id != null && REQUEST_ID.matches(id)

    /** Main thread. Starts listening, once per process, when [activity]'s launch asks for pictures in a debuggable build. */
    fun onActivityResumed(activity: Activity) {
        if (receiver != null) return
        val asked = TugboatLaunchParsers.parseBool(activity.intent?.extras?.get(EXTRA)?.toString())
        val debuggable = activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (!asked || !debuggable) return
        val next = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val id = intent.getStringExtra("requestId")
                if (!isRequestId(id)) return
                val pending = goAsync()
                take(context.applicationContext, id!!) { pending.finish() }
            }
        }
        val app = activity.applicationContext
        val filter = IntentFilter(ACTION)
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                app.registerReceiver(next, filter, SENDER_PERMISSION, null, Context.RECEIVER_EXPORTED)
            } else {
                // Below API 33 there is no export flag; the sender permission alone limits who may ask.
                @SuppressLint("UnspecifiedRegisterReceiverFlag")
                app.registerReceiver(next, filter, SENDER_PERMISSION, null)
            }
            receiver = next
        } catch (_: RuntimeException) {
            // The walk falls back to its own screen pictures.
        }
    }

    /** Main thread. Takes one picture and writes its answer off the main thread, then calls [done]. */
    fun take(context: Context, id: String, done: () -> Unit) {
        val dir = File(context.getExternalFilesDir(null) ?: context.filesDir, DIR)
        val answer = { png: ByteArray?, width: Int, height: Int, error: String? ->
            writer.execute {
                runCatching { write(dir, id, png, width, height, error) }
                done()
            }
        }
        val activity = resumedActivity()
        val window = activity?.window
        val decor = window?.decorView
        when {
            window == null || decor == null || decor.width <= 0 || decor.height <= 0 -> answer(null, 0, 0, "no_activity")
            activity?.hasWindowFocus() != true -> answer(null, 0, 0, "other_window")
            hasVisibleSurfaceView(decor) -> answer(null, 0, 0, "platform_view")
            Build.VERSION.SDK_INT < 26 -> answer(null, 0, 0, "unsupported")
            else -> {
                val bitmap = Bitmap.createBitmap(decor.width, decor.height, Bitmap.Config.ARGB_8888)
                try {
                    PixelCopy.request(window, bitmap, { result ->
                        if (result != PixelCopy.SUCCESS) {
                            bitmap.recycle()
                            answer(null, 0, 0, "capture_failed")
                        } else {
                            writer.execute {
                                val png = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
                                val (w, h) = bitmap.width to bitmap.height
                                bitmap.recycle()
                                runCatching { write(dir, id, png, w, h, null) }
                                done()
                            }
                        }
                    }, main)
                } catch (_: RuntimeException) {
                    bitmap.recycle()
                    answer(null, 0, 0, "capture_failed")
                }
            }
        }
    }

    /** A shown `SurfaceView` anywhere under [view]: its pixels are not in the window's copy. */
    fun hasVisibleSurfaceView(view: View): Boolean {
        if (view is SurfaceView && view.isShown) return true
        if (view is ViewGroup) for (i in 0 until view.childCount) if (hasVisibleSurfaceView(view.getChildAt(i))) return true
        return false
    }

    /** `<id>.png` renamed into place before `<id>.json`, so a walk that sees the JSON can read the PNG. */
    fun write(dir: File, id: String, png: ByteArray?, width: Int, height: Int, error: String?) {
        dir.mkdirs()
        val json = JSONObject()
        if (png != null) {
            val tmp = File(dir, "$id.png.tmp")
            tmp.writeBytes(png)
            check(tmp.renameTo(File(dir, "$id.png"))) { "could not place $id.png" }
            json.put("width", width).put("height", height).put("source", SOURCE)
        } else {
            json.put("error", error ?: "capture_failed")
        }
        val tmp = File(dir, "$id.json.tmp")
        tmp.writeText(json.toString())
        check(tmp.renameTo(File(dir, "$id.json"))) { "could not place $id.json" }
    }

    internal fun resetForTests(context: Context) {
        receiver?.let { runCatching { context.applicationContext.unregisterReceiver(it) } }
        receiver = null
        resumedActivity = { NavigationObservation.resumedActivity() }
    }
}
