package com.tugboat.probe

import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The cold-start hook shared by `full` and `full-nosdk` (measurement only; not in any shipped module),
 * so the two apps differ only by the Tugboat SDK. One line per launch on logcat tag `TugboatProbe`.
 * The loopback collector runs in both apps, with the same thread and socket cost.
 */
object StartupProbe {
    const val TAG = "TugboatProbe"

    @Volatile
    var startCallNanos = 0L

    /** Process fork to `Application.onCreate` (the platform's cost, not the SDK's). */
    fun procToApp(): Long = SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime()

    /** Starts the loopback collector and returns its URL. */
    fun startCollector(procToApp: Long): String {
        val server = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        Thread({ serve(server, procToApp) }, "probe-collector").apply { isDaemon = true; start() }
        return "http://127.0.0.1:${server.localPort}"
    }

    private fun serve(server: ServerSocket, procToApp: Long) {
        val seen = AtomicBoolean(false)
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
                    if (text.contains("session_start") && seen.compareAndSet(false, true)) {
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

    fun log(procToApp: Long, startMs: Double, installMs: Double, state: String) {
        Log.i(TAG, "start proc_to_app_ms=$procToApp start_ms=%.1f install_ms=%.1f state=$state".format(startMs, installMs))
    }
}
