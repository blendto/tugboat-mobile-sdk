package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import com.tugboat.android.okhttp.TugboatOkHttpInterceptor
import okhttp3.OkHttpClient
import okhttp3.Request

/** An OkHttp app with tugboat-android and the tugboat-okhttp interceptor. */
object ProbeVariant {
    fun onCreate(app: Application) = TugboatProbe.start(app, "http://127.0.0.1:9")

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
