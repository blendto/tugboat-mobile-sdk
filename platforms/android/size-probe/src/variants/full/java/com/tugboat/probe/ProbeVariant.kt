package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import com.tugboat.android.Tugboat
import com.tugboat.android.compose.ComposeMasking
import com.tugboat.android.compose.TugboatCompose
import com.tugboat.android.okhttp.TugboatOkHttpInterceptor
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * Every Tugboat piece, plus the cold-start hook ([StartupProbe]; measurement only, not in any shipped
 * module). Its twin without the SDK is `full-nosdk`: same Activity, same Compose and OkHttp, same collector.
 * One line per launch on logcat tag `TugboatProbe`:
 *
 *  - `proc_to_app_ms`: process fork to `Application.onCreate` (the platform's cost, not the SDK's)
 *  - `start_ms`: how long `Tugboat.start` blocks the main thread
 *  - `install_ms`: how long `TugboatCompose.install` takes, timed separately
 *  - `state`: the lifecycle state when `start` returned
 *  - `session_start_ms`: from the `start` call to the first request that carries `session_start`,
 *    seen by a collector on this process's loopback. The engine's periodic flush (3 s) bounds it
 *    from above, so it is the time to the first delivery, not the engine thread's own time.
 */
object ProbeVariant {
    fun onCreate(app: Application) {
        val procToApp = StartupProbe.procToApp()
        val url = StartupProbe.startCollector(procToApp)
        val t0 = System.nanoTime()
        StartupProbe.startCallNanos = t0
        TugboatProbe.start(app, url)
        val t1 = System.nanoTime()
        TugboatCompose.install(composeMasking = ComposeMasking.WholeHost)
        val t2 = System.nanoTime()
        StartupProbe.log(procToApp, (t1 - t0) / 1e6, (t2 - t1) / 1e6, "${Tugboat.lifecycleState}")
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
