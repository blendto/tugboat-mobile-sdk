package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.View
import android.widget.TextView
import com.tugboat.android.Tugboat
import com.tugboat.android.compose.ComposeMasking
import com.tugboat.android.compose.TugboatCompose
import com.tugboat.android.okhttp.TugboatOkHttpInterceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.InetAddress
import java.net.ServerSocket

/**
 * Every Tugboat piece, plus the cold-start hook (measurement only; this file is not in any shipped
 * module). One line per launch on logcat tag `TugboatProbe`:
 *
 *  - `proc_to_app_ms`: process fork to `Application.onCreate` (the platform's cost, not the SDK's)
 *  - `start_ms`: how long `Tugboat.start` blocks the main thread
 *  - `state`: the lifecycle state when `start` returned
 *  - `session_start_ms`: from the `start` call to the first request that carries `session_start`,
 *    seen by a collector on this process's loopback. The engine's periodic flush (3 s) bounds it
 *    from above, so it is the time to the first delivery, not the engine thread's own time.
 */
object ProbeVariant {
    private const val TAG = "TugboatProbe"

    @Volatile
    private var startCallNanos = 0L

    fun onCreate(app: Application) {
        val procToApp = SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime()
        val server = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        Thread({ serve(server, procToApp) }, "probe-collector").apply { isDaemon = true; start() }
        val t0 = System.nanoTime()
        startCallNanos = t0
        TugboatProbe.start(app, "http://127.0.0.1:${server.localPort}")
        TugboatCompose.install(composeMasking = ComposeMasking.WholeHost)
        val startMs = (System.nanoTime() - t0) / 1e6
        Log.i(TAG, "start proc_to_app_ms=$procToApp start_ms=%.1f state=${Tugboat.lifecycleState}".format(startMs))
    }

    private fun serve(server: ServerSocket, procToApp: Long) {
        var seen = false
        while (true) {
            val socket = server.accept()
            val arrived = System.nanoTime()
            Thread {
                socket.use {
                    val input = it.getInputStream()
                    val buffer = ByteArray(1 shl 16)
                    val text = StringBuilder()
                    it.soTimeout = 300
                    try {
                        while (true) {
                            val n = input.read(buffer)
                            if (n <= 0) break
                            text.append(String(buffer, 0, n, Charsets.ISO_8859_1))
                        }
                    } catch (_: java.net.SocketTimeoutException) {
                    }
                    if (!seen && text.contains("session_start")) {
                        seen = true
                        val ms = (arrived - startCallNanos) / 1e6
                        Log.i(TAG, "session_start session_start_ms=%.1f proc_to_app_ms=$procToApp".format(ms))
                    }
                    it.getOutputStream().apply {
                        write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".toByteArray())
                        flush()
                    }
                }
            }.start()
        }
    }

    fun content(activity: Activity): View {
        val client = OkHttpClient.Builder()
            .addInterceptor(TugboatOkHttpInterceptor { request -> request.url.encodedPath })
            .build()
        // Reachable to R8 (so the interceptor is not stripped as dead code) but never taken at launch.
        if (activity.intent.hasExtra("probe.call")) {
            client.newCall(Request.Builder().url("http://127.0.0.1:9/").build()).execute().close()
        }
        return TextView(activity).apply { text = "probe ${client.connectTimeoutMillis}" }
    }
}
