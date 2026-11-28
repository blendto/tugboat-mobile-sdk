package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import com.tugboat.android.okhttp.TugboatOkHttpInterceptor
import okhttp3.OkHttpClient

/** An OkHttp app with tugboat-android and the tugboat-okhttp interceptor. */
object ProbeVariant {
    fun onCreate(app: Application) = TugboatProbe.start(app, "http://127.0.0.1:9")

    fun content(activity: Activity): View {
        val client = OkHttpClient.Builder()
            .addInterceptor(TugboatOkHttpInterceptor { request -> request.url.encodedPath })
            .build()
        return TextView(activity).apply { text = "probe ${client.connectTimeoutMillis}" }
    }
}
