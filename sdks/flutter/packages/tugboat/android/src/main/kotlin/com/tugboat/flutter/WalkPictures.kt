package com.tugboat.flutter

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/// The launch extra a walk sets to ask for pictures of the app's own screen
/// (`TugboatLaunchOptions.walkPictures`; read only outside release builds).
const val TUGBOAT_WALK_PICTURES = "tugboat_walk_pictures"

/// The broadcast a walk sends for one picture:
/// `adb shell am broadcast -a com.tugboat.WALK_PICTURE -p <package> --es requestId <id>`.
const val WALK_PICTURE_ACTION = "com.tugboat.WALK_PICTURE"

/// Only a sender holding DUMP may ask: the adb shell has it, apps cannot get it.
const val WALK_PICTURE_SENDER_PERMISSION = "android.permission.DUMP"

/// Where the pictures go, under the app's external files dir; the walk pulls them with adb.
const val WALK_PICTURE_DIR = "tugboat/walk-pictures"

private val REQUEST_ID = Regex("^[A-Za-z0-9_-]{1,64}$")

/// Whether [id] may name a picture's files: a short token, never a path.
fun isWalkPictureRequestId(id: String?): Boolean = id != null && REQUEST_ID.matches(id)

/// Writes one answer of Dart's `take` as `<id>.png` and `<id>.json` (`width`, `height`, `source`), or `<id>.json` with
/// `error` alone. The PNG is renamed into place before the JSON is written, so a walk that sees the JSON can read the PNG.
fun writeWalkPicture(dir: File, id: String, answer: Map<*, *>?) {
    dir.mkdirs()
    val png = answer?.get("png") as? ByteArray
    val json = JSONObject()
    if (png != null) {
        val tmp = File(dir, "$id.png.tmp")
        tmp.writeBytes(png)
        if (!tmp.renameTo(File(dir, "$id.png"))) throw IllegalStateException("could not place $id.png")
        json.put("width", (answer["width"] as? Number)?.toInt() ?: 0)
        json.put("height", (answer["height"] as? Number)?.toInt() ?: 0)
        json.put("source", "sdk-flutter")
    } else {
        json.put("error", answer?.get("error") as? String ?: "capture_failed")
    }
    val tmp = File(dir, "$id.json.tmp")
    tmp.writeText(json.toString())
    if (!tmp.renameTo(File(dir, "$id.json"))) throw IllegalStateException("could not place $id.json")
}

/// Listens for a walk's picture requests while the app's launch asked for them (`listen` from Dart), asks Dart for
/// each picture on the main thread, and writes it off it. Never throws into the app.
internal class WalkPictureListener(
    private val context: Context,
    private val channel: MethodChannel,
    private val main: Handler,
) {
    private var receiver: BroadcastReceiver? = null
    private val writer: ExecutorService = Executors.newSingleThreadExecutor()

    fun start() {
        if (receiver != null) return
        val next = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val id = intent.getStringExtra("requestId")
                if (!isWalkPictureRequestId(id)) return
                val pending = goAsync()
                main.post { take(id!!) { pending.finish() } }
            }
        }
        val filter = IntentFilter(WALK_PICTURE_ACTION)
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                context.registerReceiver(next, filter, WALK_PICTURE_SENDER_PERMISSION, null, Context.RECEIVER_EXPORTED)
            } else {
                // Below API 33 there is no export flag; the sender permission alone limits who may ask.
                @SuppressLint("UnspecifiedRegisterReceiverFlag")
                context.registerReceiver(next, filter, WALK_PICTURE_SENDER_PERMISSION, null)
            }
            receiver = next
        } catch (_: RuntimeException) {
            // The walk falls back to its own screen pictures.
        }
    }

    fun stop() {
        receiver?.let { runCatching { context.unregisterReceiver(it) } }
        receiver = null
        writer.shutdown()
    }

    private fun take(id: String, done: () -> Unit) {
        val dir = File(context.getExternalFilesDir(null) ?: context.filesDir, WALK_PICTURE_DIR)
        val write = { answer: Map<*, *>? ->
            writer.execute {
                runCatching { writeWalkPicture(dir, id, answer) }
                done()
            }
        }
        channel.invokeMethod("take", null, object : MethodChannel.Result {
            override fun success(result: Any?) = write(result as? Map<*, *>)
            override fun error(code: String, message: String?, details: Any?) = write(mapOf("error" to "capture_failed"))
            override fun notImplemented() = write(mapOf("error" to "capture_failed"))
        })
    }
}
