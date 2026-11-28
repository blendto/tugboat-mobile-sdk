package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import okhttp3.OkHttpClient

/** An app that already uses OkHttp, without Tugboat. */
object ProbeVariant {
    fun onCreate(app: Application) {}

    fun content(activity: Activity): View {
        val client = OkHttpClient.Builder().build()
        return TextView(activity).apply { text = "probe ${client.connectTimeoutMillis}" }
    }
}
