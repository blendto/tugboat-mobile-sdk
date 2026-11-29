package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * `full` without the Tugboat SDK: the same Compose Activity, the same OkHttpClient (minus the Tugboat
 * interceptor), the same loopback collector and thread. The launch-time difference between this and
 * `full` is the SDK's cost. Logs the same line, with zero start and install times.
 */
object ProbeVariant {
    fun onCreate(app: Application) {
        val procToApp = StartupProbe.procToApp()
        StartupProbe.startCollector(procToApp)
        StartupProbe.log(procToApp, 0.0, 0.0, "none")
    }

    fun content(activity: Activity): View {
        val client = OkHttpClient.Builder().build()
        // Same shape as `full`: a reachable call that is never taken at launch.
        if (activity.intent.hasExtra("probe.call")) {
            client.newCall(Request.Builder().url("http://127.0.0.1:9/").build()).execute().close()
        }
        return TextView(activity).apply { text = "probe ${client.connectTimeoutMillis}" }
    }
}
