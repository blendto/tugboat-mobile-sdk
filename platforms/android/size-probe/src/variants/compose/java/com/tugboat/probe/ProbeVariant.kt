package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import com.tugboat.android.compose.ComposeMasking
import com.tugboat.android.compose.TugboatCompose

/** A Compose app with tugboat-android and the tugboat-compose adapter installed. */
object ProbeVariant {
    fun onCreate(app: Application) {
        TugboatProbe.start(app, "http://127.0.0.1:9")
        TugboatCompose.install(composeMasking = ComposeMasking.WholeHost)
    }

    fun content(activity: Activity): View = TextView(activity)
}
